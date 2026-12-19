import XCTest

@MainActor final class QuranCoachUITests: XCTestCase {
    func testCoachRepetitionResumeMethodsAndDiscardAtDefaultSize() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        tapBegin(app)
        let toCoach = app.buttons["quran-readgrade-to-coach"]
        XCTAssertTrue(toCoach.waitForExistence(timeout: 15), app.debugDescription); toCoach.tap()
        let advance = app.buttons["quran-session-advance"]
        XCTAssertTrue(advance.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(advance.label, "كرّرتها ٠ من ٥")
        advance.tap()
        waitLabel(advance, contains: "١ من ٥")
        advance.tap()
        waitLabel(advance, contains: "٢ من ٥")
        attach(app, "M2-V02-hifz-L")
        app.buttons["quran-session-full-page"].tap()
        XCTAssertTrue(app.buttons["quran-session-show-tools"].waitForExistence(timeout: 5))
        attach(app, "M2-V02-full-page-L")
        app.buttons["quran-session-show-tools"].tap()
        waitLabel(advance, contains: "٢ من ٥")
        app.terminate(); app.launch()
        let resume = app.buttons["quran-resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 20)); resume.tap()
        waitLabel(advance, contains: "٢ من ٥")
        app.buttons["quran-session-hint"].tap()
        let method = app.buttons["quran-session-method"]
        // The hint is saved before the controls take taps again.
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: method); waitForExpectations(timeout: 10)
        method.tap()
        XCTAssertTrue(app.buttons["quran-method-completeAyah"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["quran-method-voice"].exists)
        attach(app, "M2-V02-methods-L")
        app.buttons["quran-method-completeAyah"].tap()
        waitLabel(advance, contains: "سمّعتها")
        app.buttons["quran-session-close"].tap()
        XCTAssertTrue(app.buttons["quran-session-keep"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["quran-session-save-partial"].exists)
        XCTAssertTrue(app.buttons["quran-session-discard"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["quran-session-discard-explanation"].exists)
        // Owner 27 Nov: leaving today's hifz says what it costs the khatma in days.
        let delay = app.staticTexts["quran-session-delay-line"]
        XCTAssertTrue(delay.exists, app.debugDescription)
        XCTAssertTrue(delay.label.hasPrefix("تأجيل ورد اليوم يؤخر الختمة "), delay.label)
        attach(app, "M2-V02-exit-L")
        app.buttons["quran-session-keep"].tap()
        XCTAssertTrue(app.staticTexts["quran-coverage-title"].waitForExistence(timeout: 15))
        let savedResume = app.buttons["quran-resume"]
        XCTAssertTrue(savedResume.waitForExistence(timeout: 5), "Keeping the draft leaves the session resumable")
        savedResume.tap()
        XCTAssertTrue(app.buttons["quran-session-close"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["quran-session-close"].tap()
        XCTAssertTrue(app.buttons["quran-session-discard"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["quran-session-discard"].tap()
        XCTAssertTrue(app.staticTexts["quran-coverage-title"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["quran-resume"].exists)
        app.terminate()
    }
    /// Owner 19 Dec 2026: in the ayah-by-ayah coach an ayah already known moves on in one tap («أحفظها، التالية»).
    func testKnownAyahSkipsItsRepetitions() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        tapBegin(app)
        let toCoach = app.buttons["quran-readgrade-to-coach"]
        XCTAssertTrue(toCoach.waitForExistence(timeout: 15), app.debugDescription); toCoach.tap()
        let advance = app.buttons["quran-session-advance"]
        waitLabel(advance, contains: "٠ من ٥")
        advance.tap()
        waitLabel(advance, contains: "١ من ٥")
        let skip = app.buttons["quran-session-skip-ayah"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5), app.debugDescription)
        attach(app, "Q-1219-hifz-skip-ayah-L")
        // Owner 19 Dec 2026: a hard ayah takes one more repetition.
        let more = app.buttons["quran-session-repeat-more"]
        XCTAssertTrue(more.exists, app.debugDescription); more.tap()
        waitLabel(advance, contains: "١ من ٦")
        skip.tap()
        waitLabel(advance, contains: "٠ من ٥")
        app.terminate()
    }
    /// Owner 22 Nov: «ابدأ» opens read-then-grade: the passage in front, one grade, then «أنهِ وسجّل».
    func testHifzStartsWithReadThenGrade() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        tapBegin(app)
        let advance = app.buttons["quran-session-advance"]
        XCTAssertTrue(advance.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "اقرأ ثم قيّم")).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["quran-readgrade-to-coach"].exists)
        XCTAssertFalse(app.buttons["quran-session-hint"].exists, "no ayah-by-ayah controls in read-then-grade")
        app.buttons["quran-session-close"].tap()
        let keep = app.buttons["quran-session-keep"]
        XCTAssertTrue(keep.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["quran-session-save-partial"].exists)
        attach(app, "owner-quran-readgrade-exit-L")
        keep.tap()
        let resume = app.buttons["quran-resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 10), app.debugDescription); resume.tap()
        XCTAssertTrue(advance.waitForExistence(timeout: 15), app.debugDescription)
        let passage = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "،")).firstMatch
        XCTAssertTrue(passage.waitForExistence(timeout: 10), "the passage is visible")
        for _ in 0..<6 where !advance.label.contains("سجّل") {
            advance.tap()
            let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: advance)
            XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 10), .completed)
        }
        let grade = app.buttons["quran-coach-grade-mastered"]
        XCTAssertTrue(grade.waitForExistence(timeout: 10), app.debugDescription); grade.tap()
        let save = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@ AND enabled == true", "أنهِ وسجّل"), object: advance)
        XCTAssertEqual(XCTWaiter.wait(for: [save], timeout: 10), .completed, app.debugDescription)
        advance.tap()
        XCTAssertTrue(app.staticTexts["quran-day-close-title"].waitForExistence(timeout: 15), app.debugDescription)
        app.terminate()
    }
    private func waitLabel(_ element: XCUIElement, contains text: String) {
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@ AND enabled == true", text), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 12), .completed)
    }
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
    /// «ابدأ» can sit under the floating tab bar at the end of the home: scroll it above the bar before tapping.
    private func tapBegin(_ app: XCUIApplication) {
        let begin = app.buttons["quran-begin"]
        XCTAssertTrue(begin.waitForExistence(timeout: 20), app.debugDescription)
        let bar = app.tabBars.firstMatch
        for _ in 0..<4 where bar.exists && begin.frame.maxY > bar.frame.minY - 4 { app.swipeUp(velocity: .slow) }
        attach(app, "Q-1219-home-wird-L")
        begin.tap()
        // The wird opens on the bridge from yesterday's wird when there is one; «ابدأ الورد» moves on to today's.
        let advance = app.buttons["quran-session-advance"]
        XCTAssertTrue(advance.waitForExistence(timeout: 15), app.debugDescription)
        if advance.label == "ابدأ الورد" {
            attach(app, "Q-1219-bridge-L")
            advance.tap()
            let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@ AND enabled == true", "ابدأ الورد"), object: advance)
            XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 10), .completed, app.debugDescription)
        }
    }
}
