import XCTest

extension XCUIApplication {
    /// The home's write control: the capsule in today's card (`diary-write`) or the card itself / the bottom bar (`diary-today`); both open today's page.
    var diaryOpener: XCUIElement { buttons.matching(NSPredicate(format: "identifier IN %@", ["diary-write", "diary-today"])).firstMatch }
    /// The home's «⋯» doors (`diary-days`, `diary-home-letters`, `diary-customize`) live in its menu since 4 Dec 2026: the menu is opened first
    /// when the door is not on screen already, so a test reads like it did when the door was a button.
    func diaryDoor(_ id: String) -> XCUIElement {
        let direct = buttons[id].firstMatch
        if direct.exists { return direct }
        let more = buttons["diary-home-more"]
        if more.waitForExistence(timeout: 25) { more.tap() }
        return buttons[id].firstMatch
    }
    /// «السنين» in the archive (owner, 10 Dec 2026): a month of the shown year opens its days.
    func tapDiaryMonth(_ month: Int) {
        let tile = buttons["diary-month-" + String(month)]
        XCTAssertTrue(tile.waitForExistence(timeout: 15), debugDescription)
        for _ in 0..<5 where !tile.isHittable { swipeUp(velocity: .slow) }
        tile.tap()
        XCTAssertTrue(buttons["diary-calendar-scale-year"].waitForExistence(timeout: 10), debugDescription)
    }
    /// The day page closes with its own button when it is presented alone, and with the navigation back button when the diary home embeds it.
    func closeDiaryDay() {
        let close = buttons["diary-day-close"]
        if close.waitForExistence(timeout: 2) { close.tap() } else { navigationBars.buttons.firstMatch.tap() }
    }
    /// The home's write button opens today's page with its one field focused; the full page (formatting, camera, files, voice bar) is its expand button.
    func openDiaryEditorFromHome() {
        // After a pushed page closes, the docked window needs a moment before it takes a tap.
        let opener = diaryOpener
        _ = opener.waitForExistence(timeout: 10)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: opener)
        _ = XCTWaiter.wait(for: [ready], timeout: 10)
        opener.tap()
        // With words already in the field (a restored draft) the same button is named for what it does with them.
        let expand = buttons.matching(NSPredicate(format: "identifier IN %@", ["diary-day-write", "diary-inline-expand"])).firstMatch
        XCTAssertTrue(expand.waitForExistence(timeout: 20), "Today's page must offer the full writing page")
        expand.tap()
    }
}
