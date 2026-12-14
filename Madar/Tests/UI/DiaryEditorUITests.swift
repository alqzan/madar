import XCTest
import UIKit

@MainActor final class DiaryEditorUITests: XCTestCase {
    // Two obsolete tests (inline transcript discard sheet; system microphone prompt) were deleted on 23 Nov 2026.
    /// Seed with scripts/seed-diary-photos.swift; the following day's photo must
    /// never enter this day's suggestions. Only synthetic simulator assets are used.
    func testDayPhotosLinkOnce() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MADAR_TEST_PHOTOS_SEEDED"] == "1", "Requires the explicit synthetic simulator Photos fixture")
        continueAfterFailure = false
        let fixtureDay = syntheticPhotoDay()
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .photos)
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": "empty",
            "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "\(fixtureDay)T15:00:00+03:00"]
        app.launch()
        XCTAssertTrue(app.diaryOpener.waitForExistence(timeout: 25), app.debugDescription)
        app.openDiaryEditorFromHome()
        let hideKeyboard = app.buttons["diary-editor-hide-keyboard"]
        if hideKeyboard.waitForExistence(timeout: 5) { hideKeyboard.tap() }
        let permission = app.buttons["diary-day-photos-allow"]
        if permission.waitForExistence(timeout: 3) {
            permission.tap()
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let allow = system.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'full' OR label CONTAINS 'كامل' OR label CONTAINS 'كل الصور' OR label CONTAINS 'جميع الصور'")).firstMatch
            XCTAssertTrue(allow.waitForExistence(timeout: 8), system.debugDescription)
            for _ in 0..<3 where allow.exists {
                allow.tap()
                if allow.waitForNonExistence(timeout: 3) { break }
            }
            XCTAssertFalse(allow.exists, system.debugDescription)
            app.activate()
        }
        let composerStrip = app.descendants(matching: .any)["diary-composer-photo-strip"]
        XCTAssertTrue(composerStrip.waitForExistence(timeout: 10), app.debugDescription)
        let photos = composerStrip.buttons.matching(identifier: "diary-day-photo")
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(photos.count, 1,
                       "The expanded composer should show only \(fixtureDay), not the following day's photo: \(photos.debugDescription)")
        XCTAssertEqual(photos.firstMatch.label, "أضف هذه الصورة إلى صفحة اليوم")
        capture(app, "M3-20-day-photos-before-L")
        photos.firstMatch.tap()
        XCTAssertTrue(photos.firstMatch.waitForNonExistence(timeout: 15), app.debugDescription)
        capture(app, "M3-20-day-photos-linked-L")
        // The photo is saved the moment it is linked; the page has nothing else to save, so «تمّ» closes it.
        app.buttons["diary-editor-save"].tap()
        if app.buttons["diary-today"].waitForExistence(timeout: 5) { app.buttons["diary-today"].tap() }
        XCTAssertTrue(app.buttons["افتح الصورة"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "افتح الصورة")).count, 1)
        capture(app, "M3-20-day-photo-saved-L")
        app.terminate(); app.launch()
        XCTAssertTrue(app.diaryOpener.waitForExistence(timeout: 25)); app.openDiaryEditorFromHome()
        if hideKeyboard.waitForExistence(timeout: 5) { hideKeyboard.tap() }
        XCTAssertTrue(app.textViews["diary-editor-text"].waitForExistence(timeout: 10))
        XCTAssertFalse(photos.firstMatch.exists, "A linked asset must not be suggested again after relaunch")
        capture(app, "M3-20-day-photos-reopened-L")
        app.terminate()
    }

    private func launch(_ fixture: String) -> XCUIApplication {
        let app = XCUIApplication(); app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": fixture, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        app.launch(); XCTAssertTrue(app.diaryOpener.waitForExistence(timeout: 25)); return app
    }

    func testReadingModeRestoresTheLastVisibleEntryAfterClosingAndReopening() throws {
        continueAfterFailure = false
        let app = launch("today")
        app.buttons["diary-today"].tap()
        let done = app.buttons["diary-keyboard-done"]
        if done.waitForExistence(timeout: 5) { done.tap() }

        func openReader() {
            app.buttons["diary-day-more"].tap()
            app.buttons["اقرأ"].tap()
            XCTAssertTrue(app.buttons["diary-reading-close"].waitForExistence(timeout: 10), app.debugDescription)
        }
        let lastEntry = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "وصلت إلى آخر ما كتبت اليوم")).firstMatch
        openReader()
        for _ in 0..<6 where !lastEntry.isHittable { app.swipeUp(velocity: .slow) }
        capture(app, "Madar-reading-position-first-open")
        XCTAssertTrue(lastEntry.isHittable, app.debugDescription)
        app.buttons["diary-reading-close"].tap()

        openReader()
        XCTAssertTrue(lastEntry.isHittable, "Reading mode should restore the last entry and its scroll offset")
        capture(app, "Madar-reading-position-restored-L")
        app.buttons["diary-reading-close"].tap()
    }

    /// Owner 12 Nov: every day shows its own library photos by default, not only today.
    func testPastDayShowsItsLibraryPhotosAutomatically() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MADAR_TEST_PHOTOS_SEEDED"] == "1", "Requires the explicit synthetic simulator Photos fixture")
        continueAfterFailure = false
        let fixtureDay = syntheticPhotoDay()
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": "empty",
            "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "\(syntheticPhotoDay(offset: 1))T15:00:00+03:00"]
        app.launch()
        XCTAssertTrue(app.diaryOpener.waitForExistence(timeout: 25), app.debugDescription)
        app.openDiaryEditorFromHome()
        let photos = app.buttons.matching(identifier: "diary-day-photo")
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 15), "Today (\(syntheticPhotoDay(offset: 1))) shows its own photo")
        XCTAssertEqual(photos.count, 1, "The later day should show exactly its own synthetic photo")
        app.buttons["diary-editor-save"].tap()
        // The «أمس» tab left on 14 Nov; the past day opens by its link.
        app.open(URL(string: "madar://notes/day/\(fixtureDay)")!)
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 10), "A past day shows its photo too: " + app.debugDescription)
        XCTAssertEqual(photos.count, 1, "The earlier day should show exactly its own synthetic photo (\(fixtureDay))")
    }
    func testClosingBlankEditorDoesNotRestoreAnEmptyDraft() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.resetAuthorizationStatus(for: .microphone)
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": "empty", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        app.launch(); XCTAssertTrue(app.diaryOpener.waitForExistence(timeout: 25), app.debugDescription)
        app.openDiaryEditorFromHome()
        let text = app.textViews["diary-editor-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 10), app.debugDescription)
        let hideKeyboard = app.buttons["diary-editor-hide-keyboard"]
        if hideKeyboard.waitForExistence(timeout: 5) { hideKeyboard.tap() }
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), app.debugDescription)
        capture(app, "M3-V06-empty-before-L")
        app.buttons["diary-editor-save"].tap()   // 14 Nov: «تمّ» folds an empty surface and writes nothing
        // Closing the page returns to today's page, where the writing began; one more step is home.
        app.closeDiaryDay()
        XCTAssertTrue(app.diaryOpener.waitForExistence(timeout: 10), app.debugDescription)

        app.openDiaryEditorFromHome()
        XCTAssertTrue(text.waitForExistence(timeout: 10), app.debugDescription)
        if hideKeyboard.waitForExistence(timeout: 5) { hideKeyboard.tap() }
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.staticTexts["مسودة مستعادة"].exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts["اكتب ما تيسّر…"].exists, app.debugDescription)
        capture(app, "M3-V06-empty-after-reopen-L")
        app.buttons["diary-editor-save"].tap()
    }
    func testDraftRelaunchAndPickerCancelKeepContent() throws {
        continueAfterFailure = false
        let app = launch("empty"); app.openDiaryEditorFromHome()
        let text = app.textViews["diary-editor-text"]; XCTAssertTrue(text.waitForExistence(timeout: 10)); text.typeText("مسودة من الصفحة")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "المسودة محفوظة")).firstMatch.waitForExistence(timeout: 10)); capture(app, "M3-V06-editor-keyboard-L")
        app.buttons["diary-editor-hide-keyboard"].tap(); capture(app, "M3-V06-editor-L")
        app.terminate(); app.launch(); XCTAssertTrue(app.diaryOpener.waitForExistence(timeout: 25)); app.openDiaryEditorFromHome()
        XCTAssertTrue(text.waitForExistence(timeout: 10)); XCTAssertEqual(text.value as? String, "مسودة من الصفحة")
        app.buttons["diary-editor-photo"].tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "إلغاء"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8)); cancel.tap()
        XCTAssertEqual(text.value as? String, "مسودة من الصفحة")
        app.buttons["diary-editor-save"].tap()
        XCTAssertTrue(app.staticTexts["مسودة من الصفحة"].waitForExistence(timeout: 10))
    }
    func testLeavingExpandedEditorSavesDraftBeforeRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": "empty",
                                 "MADAR_UI_DIARY_DRAFT_BACKGROUND": "1", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
                                 "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        app.launch()
        XCTAssertTrue(app.diaryOpener.waitForExistence(timeout: 25))
        app.openDiaryEditorFromHome()
        let editor = app.textViews["diary-editor-text"]
        let paragraph = "كتبت هذه المسودة قبل أن أغادر"
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        editor.typeText(paragraph)
        let savedDraft = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "المسودة محفوظة")).firstMatch
        XCTAssertFalse(savedDraft.exists, "The synthetic fixture leaves the draft pending until the app backgrounds")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(savedDraft.waitForExistence(timeout: 10), app.debugDescription)

        app.terminate()
        app.launch()
        XCTAssertTrue(app.diaryOpener.waitForExistence(timeout: 25))
        app.openDiaryEditorFromHome()
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertEqual(editor.value as? String, paragraph)
        XCTAssertFalse(app.staticTexts[paragraph].exists, "The expanded draft is only committed when the writer finishes")
        app.buttons["diary-editor-save"].tap()
        XCTAssertTrue(app.staticTexts[paragraph].waitForExistence(timeout: 10))
    }
    /// Owner, 5 Dec 2026: the grown surface repeats nothing from the page (no «كتبت في هذه الصفحة» echo, no attachment summary) and has one «تمّ».
    func testGrownSurfaceHasOneDoneAndNoEcho() throws {
        continueAfterFailure = false
        let app = launch("editor"); app.openDiaryEditorFromHome()
        XCTAssertTrue(app.textViews["diary-editor-text"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["diary-editor-saved-context"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["diary-editor-saved-media"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "diary-editor-save").count, 1)
        XCTAssertEqual(app.buttons["diary-editor-save"].label, "تمّ")
        XCTAssertFalse(app.buttons["diary-editor-cancel"].exists, "No separate cancel for new words: autosave keeps the draft")
        capture(app, "OWNER-writing-calm-L")
        app.buttons["diary-editor-save"].tap()
        app.closeDiaryDay()
        XCTAssertTrue(app.diaryOpener.waitForExistence(timeout: 10), app.debugDescription)
    }
    func testReturnCommitsOneTimestampedEntryAndLeavesTheComposerOpen() throws {
        continueAfterFailure = false
        let app = launch("empty"); app.diaryOpener.tap()
        let field = app.textFields["diary-inline-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), app.debugDescription)

        field.typeText("الأولى")
        field.typeText(XCUIKeyboardKey.return.rawValue)
        XCTAssertTrue(field.exists, "Return should keep the inline composer open for the next entry.")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard should stay available between entries.")
        let firstDraftCleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", ""), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [firstDraftCleared], timeout: 10), .completed, app.debugDescription)

        field.typeText("الثانية")
        field.typeText(XCUIKeyboardKey.return.rawValue)
        let secondDraftCleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", ""), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [secondDraftCleared], timeout: 10), .completed, app.debugDescription)

        field.typeText(XCUIKeyboardKey.return.rawValue)
        field.typeText(XCUIKeyboardKey.return.rawValue)
        app.buttons["diary-keyboard-done"].tap()
        let lines = app.staticTexts.matching(identifier: "diary-day-line")
        XCTAssertEqual(lines.count, 2, "Each Return commits one nonempty entry, and empty Returns create no blank entries.\n\(app.debugDescription)")
        let committedText = lines.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(committedText.contains(where: { $0.contains("الأولى") }), committedText.joined(separator: " | "))
        XCTAssertTrue(committedText.contains(where: { $0.contains("الثانية") }), committedText.joined(separator: " | "))
        XCTAssertEqual(app.staticTexts.matching(identifier: "diary-day-line-time").count, 2,
                       "Each committed entry has its own timestamp.")
        app.closeDiaryDay()
    }

    func testTwentyLinePasteStaysOneEntryAcrossReturnAndUndo() throws {
        continueAfterFailure = false
        let app = launch("empty"); app.openDiaryEditorFromHome()
        let field = app.textViews["diary-editor-text"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)

        let pastedLines = (1...20).map { "مقطع-\($0)" }
        let pasted = pastedLines.joined(separator: "\n")
        UIPasteboard.general.string = pasted
        field.tap()
        field.press(forDuration: 1.1)
        let pasteAction = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["Paste", "لصق"])).firstMatch
        XCTAssertTrue(pasteAction.waitForExistence(timeout: 5), app.debugDescription)
        pasteAction.tap()
        let pastedIntoField = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", pasted), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [pastedIntoField], timeout: 10), .completed, app.debugDescription)

        field.typeText(XCUIKeyboardKey.return.rawValue)
        let sent = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", ""), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [sent], timeout: 10), .completed, app.debugDescription)
        app.buttons["diary-editor-save"].tap()

        let lines = app.staticTexts.matching(identifier: "diary-day-line")
        let oneEntry = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 1"), object: lines)
        XCTAssertEqual(XCTWaiter.wait(for: [oneEntry], timeout: 10), .completed, app.debugDescription)
        let committed = lines.firstMatch.label
        XCTAssertTrue(committed.contains("مقطع-1") && committed.contains("مقطع-20"), committed)
        XCTAssertEqual(app.staticTexts.matching(identifier: "diary-day-line-time").count, 1,
                       "The entire paste is one timestamped entry.")

        let undo = app.descendants(matching: .any)["diary-day-undo"].buttons["undo-button"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), app.debugDescription)
        undo.tap()
        XCTAssertTrue(lines.firstMatch.waitForNonExistence(timeout: 10), app.debugDescription)
        app.closeDiaryDay()
        app.openDiaryEditorFromHome()
        let restored = app.textViews["diary-editor-text"]
        XCTAssertTrue(restored.waitForExistence(timeout: 10), app.debugDescription)
        let restoredPaste = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", pasted), object: restored)
        XCTAssertEqual(XCTWaiter.wait(for: [restoredPaste], timeout: 10), .completed, app.debugDescription)
        app.closeDiaryDay()
    }

    func testFormattedEditBackgroundReturnKeepsTheIndependentDraft() throws {
        continueAfterFailure = false
        let app = launch("editBackground")
        app.buttons["diary-today"].tap()
        let original = app.staticTexts.matching(identifier: "diary-day-line").firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(original.label.contains("نص منسق"), original.label)
        original.press(forDuration: 1.1)
        let edit = app.buttons["عدّل السطر"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), app.debugDescription)
        edit.tap()

        let field = app.textViews["diary-editor-text"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        field.typeText(" جديد")
        XCUIDevice.shared.press(.home)
        app.activate()

        let restoredDraft = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "مسودة مستقلة"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [restoredDraft], timeout: 15), .completed, app.debugDescription)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        field.typeText(XCUIKeyboardKey.return.rawValue)
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", ""), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: 10), .completed, app.debugDescription)
        app.buttons["diary-editor-save"].tap()

        let lines = app.staticTexts.matching(identifier: "diary-day-line")
        let twoLines = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: lines)
        XCTAssertEqual(XCTWaiter.wait(for: [twoLines], timeout: 10), .completed, app.debugDescription)
        let labels = lines.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(labels.contains(where: { $0.contains("نص منسق جديد") }), labels.joined(separator: " | "))
        XCTAssertTrue(labels.contains(where: { $0.contains("مسودة مستقلة") }), labels.joined(separator: " | "))
        app.closeDiaryDay()
    }
    func testNearbyDiaryLinesShareOneVisibleTimeLabelPerFifteenMinuteGroup() throws {
        continueAfterFailure = false
        let app = launch("timelineGroups")
        app.buttons["diary-today"].tap()
        let lines = app.staticTexts.matching(identifier: "diary-day-line")
        XCTAssertTrue(lines.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        for _ in 0..<5 where !lines.firstMatch.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(lines.element(matching: NSPredicate(format: "label == %@", "فكرة بدأت بها.")).waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(lines.count, 5, "Time grouping is a visual projection; it must keep all five diary entries.")
        capture(app, "Diary-time-grouping-L")
        let first = lines.element(matching: NSPredicate(format: "label == %@", "فكرة بدأت بها."))
        first.press(forDuration: 1.1)
        XCTAssertTrue(app.buttons["عدّل السطر"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["عدّل السطر"].tap()
        let exactTime = app.staticTexts.matching(identifier: "diary-day-line-time").matching(NSPredicate(format: "label CONTAINS %@", "٨:٠٠")).firstMatch
        XCTAssertTrue(exactTime.waitForExistence(timeout: 8), app.debugDescription)
        app.buttons["diary-inline-chip-clear"].tap()
        app.closeDiaryDay()
    }
    func testDayIsOneFlowWithTheWholeTranscriptAndInsertBetweenLines() throws {
        continueAfterFailure = false
        let app = launch("editor"); app.buttons["diary-today"].tap()
        XCTAssertTrue(app.staticTexts["diary-audio-transcript-text"].waitForExistence(timeout: 10), app.debugDescription)
        capture(app, "FLOW-day-L")
        // 10 Nov owner: no «اكتب هنا» capsule between every item; a line's own menu writes right after it.
        XCTAssertFalse(app.buttons["diary-flow-insert"].exists)
        // Quick win 6: no «⋯» above each line; the long-press menu holds the line's actions.
        let firstLine = app.staticTexts.matching(identifier: "diary-day-line").firstMatch
        XCTAssertTrue(firstLine.waitForExistence(timeout: 5), app.debugDescription)
        firstLine.press(forDuration: 1.1)
        let after = app.buttons["diary-line-write-after"].firstMatch
        XCTAssertTrue(after.waitForExistence(timeout: 5), app.debugDescription)
        after.tap()
        // The line is written right on the page, in the field at its foot: no separate writing page.
        let field = app.textFields["diary-inline-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["diary-inline-chip-clear"].exists, app.debugDescription)
        field.tap(); field.typeText("سطر بين سطرين")
        capture(app, "FLOW-inline-composer-L")
        // 14 Nov: no send button for new words; «تمّ» above the keyboard ends the field and writes the line.
        XCTAssertFalse(app.buttons["diary-inline-send"].exists)
        app.buttons["diary-keyboard-done"].tap()
        XCTAssertTrue(app.staticTexts["سطر بين سطرين"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["diary-inline-chip-clear"].exists)
        // Quick win 5: a tap writes after the line; changing it is in the long-press menu («عدّل السطر»), same field, no sheet.
        app.staticTexts["سطر بين سطرين"].firstMatch.press(forDuration: 1.1)
        app.buttons["عدّل السطر"].firstMatch.tap()
        XCTAssertTrue(app.buttons["diary-inline-chip-clear"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(field.value as? String, "سطر بين سطرين")
        field.tap(); field.typeText(" وأكثر")
        app.buttons["diary-inline-send"].tap()
        XCTAssertTrue(app.staticTexts["سطر بين سطرين وأكثر"].waitForExistence(timeout: 10), app.debugDescription)
    }
    func testSavedMediaPlaybackTranscriptCorrectionAndFilePreview() throws {
        continueAfterFailure = false
        let app = launch("editor"); app.buttons["diary-today"].tap()
        // Today's dock opens the page with the cursor in the field; the keyboard is put away so the whole flow can be scrolled.
        let done = app.buttons["diary-keyboard-done"]
        if done.waitForExistence(timeout: 5) { done.tap() }
        let play = app.buttons["diary-play-33333333-3333-4333-8333-333333330002"]
        for _ in 0..<5 where !play.isHittable { app.swipeUp() }; XCTAssertTrue(play.isHittable); play.tap()
        // The transcript is always on the page; its inline editor replaced the old sheet.
        let edit = app.buttons["diary-audio-transcript-open"].firstMatch
        // The floating «اكتب» bar covers the bottom of the page; scroll until the button sits above it.
        let write = app.buttons["diary-day-write"]
        for _ in 0..<5 where !edit.isHittable || (write.exists && edit.frame.maxY > write.frame.minY) { app.swipeUp() }; edit.tap()
        let text = app.descendants(matching: .any)["diary-audio-transcript-edit"].firstMatch; XCTAssertTrue(text.waitForExistence(timeout: 10)); text.tap(); text.typeText(" أضفت تصحيحًا.")
        let saveInline = app.buttons["diary-audio-transcript-save-inline"]
        for _ in 0..<5 where !saveInline.isHittable || (write.exists && saveInline.frame.maxY > write.frame.minY) { app.swipeUp() }
        saveInline.tap()
        let saved = app.descendants(matching: .any).matching(identifier: "diary-audio-transcript-text").firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 10), app.debugDescription)
        expectation(for: NSPredicate(format: "label CONTAINS %@", "أضفت تصحيحًا"), evaluatedWith: saved); waitForExpectations(timeout: 10)
        capture(app, "M3-V06-audio-in-day-L")
        let document = app.buttons["diary-media-33333333-3333-4333-8333-333333330003"]
        for _ in 0..<5 where !document.isHittable { app.swipeUp() }; document.tap()
        XCTAssertTrue(app.navigationBars["ورقة"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.otherElements["QLPreviewControllerView"].exists); capture(app, "M3-V06-file-preview-L")
        app.navigationBars["ورقة"].buttons["تم"].tap()
        XCTAssertTrue(app.buttons["diary-day-write"].waitForExistence(timeout: 8))
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = app.screenshot(), shot = XCTAttachment(screenshot: image); shot.name = name; shot.lifetime = .keepAlways; add(shot)
        if let dir = ProcessInfo.processInfo.environment["MADAR_SHOT_DIR"] { try? image.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")) }
    }

    private func syntheticPhotoDay(offset: Int = 0) -> String {
        let base = ProcessInfo.processInfo.environment["MADAR_TEST_PHOTO_DAY"] ?? "2001-04-17"
        let parser = ISO8601DateFormatter()
        guard let date = parser.date(from: base + "T12:00:00+03:00") else { return base }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = calendar.date(byAdding: .day, value: offset, to: date) ?? date
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: day)
    }
}
