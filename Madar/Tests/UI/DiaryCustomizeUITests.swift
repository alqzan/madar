import XCTest

@MainActor final class DiaryCustomizeUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": "home", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        app.launch(); return app
    }
    /// The home has one shape and a fixed front (29 Nov 2026); search and reset still work.
    func testSearchResetAndNoLayoutChoices() throws {
        continueAfterFailure = false
        let app = launch()
        XCTAssertTrue(app.buttons["diary-customize"].waitForExistence(timeout: 25)); app.buttons["diary-customize"].tap()
        XCTAssertTrue(app.buttons["diary-customize-section-memory"].waitForExistence(timeout: 10))
        capture(app, "M3-V04-customize-L")
        XCTAssertFalse(app.buttons["option-notes.homeShape-echoes"].exists || app.buttons["option-notes.homeShape-margin"].exists, "The home has one shape; no picker")
        // 29 Nov 2026: the front is fixed; no block toggles, no memory-size or «إذا لا ذكرى» choice.
        XCTAssertFalse(app.switches["diary-block-days"].exists)
        XCTAssertFalse(app.buttons["option-notes.memorySize-medium"].exists)
        let back = app.buttons["diary-customize-back"]
        let search = app.textFields["diary-customize-search"]; XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); search.typeText("الهامش")
        let brown = app.buttons["option-notes.secondInk-brown"]; reveal(brown, app); brown.tap()
        search.tap()
        let value = (search.value as? String) ?? ""; search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count)); search.typeText("\n")
        let reset = app.buttons["diary-customize-reset"]; reveal(reset, app, down: true); reset.tap()
        XCTAssertTrue(app.buttons["diary-customize-reset-confirm"].firstMatch.waitForExistence(timeout: 5)); app.buttons["diary-customize-reset-confirm"].firstMatch.tap()
        // Decision 22 Nov 2026: a confirmed reset of every setting offers undo (the protocol keeps a reset undoable).
        XCTAssertTrue(app.buttons.matching(identifier: "undo-button").firstMatch.waitForExistence(timeout: 5), "A confirmed reset offers undo")
        reveal(back, app, down: true); back.tap()
        XCTAssertTrue(app.buttons["diary-write"].waitForExistence(timeout: 10), app.debugDescription)
    }
    func testDictationFirstPromotesTheRecorderWithoutStartingIt() throws {
        continueAfterFailure = false
        let app = launch()
        let customize = app.buttons["diary-customize"]
        XCTAssertTrue(customize.waitForExistence(timeout: 25), app.debugDescription)
        customize.tap()
        let ink = app.buttons["diary-customize-section-ink"]
        reveal(ink, app); ink.tap()
        let setting = app.switches["setting-notes.dictationFirst"]
        reveal(setting, app); setting.tap()
        let switchedOn = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: setting)
        XCTAssertEqual(XCTWaiter.wait(for: [switchedOn], timeout: 8), .completed, app.debugDescription)
        let back = app.buttons["diary-customize-back"]
        reveal(back, app, down: true); back.tap()

        app.open(URL(string: "madar://notes/write")!)
        let recorder = app.buttons["diary-editor-record"]
        let photos = app.buttons["diary-editor-photo"]
        XCTAssertTrue(recorder.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(photos.exists, app.debugDescription)
        XCTAssertGreaterThan(recorder.frame.midX, photos.frame.midX, "The recorder leads the RTL toolbar")
        XCTAssertFalse(app.descendants(matching: .any)["diary-inline-voice"].exists, "Recording still needs a tap")
        capture(app, "OWNER-diary-dictation-first-L")
    }

    private func reveal(_ element: XCUIElement, _ app: XCUIApplication, down: Bool = false) {
        for _ in 0..<8 where !element.isHittable { if down { app.swipeDown() } else { app.swipeUp() } }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }
    private func capture(_ app: XCUIApplication, _ name: String) { let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot) }
}
