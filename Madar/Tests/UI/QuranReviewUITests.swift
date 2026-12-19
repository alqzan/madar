import XCTest

@MainActor final class QuranReviewUITests: XCTestCase {
    func testCoveredReviewRevealFlagResumeGradeAndPartialExitAtDefaultSize() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-16T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        tapBegin(app)
        let advance = app.buttons["quran-session-advance"]
        XCTAssertTrue(advance.waitForExistence(timeout: 15), app.debugDescription)
        // The fixture's pages are mastered and recent, so each starts with one whole-page check.
        XCTAssertEqual(advance.label, "سمّعته كاملًا")
        XCTAssertTrue(app.staticTexts["quran-session-stage"].label.contains("وجه متقن"), app.staticTexts["quran-session-stage"].label)
        let closeFrame = app.buttons["quran-session-close"].frame
        XCTAssertGreaterThanOrEqual(closeFrame.minX, app.frame.minX, "Close button: \(closeFrame), window: \(app.frame)")
        XCTAssertLessThanOrEqual(closeFrame.maxX, app.frame.maxX, "Close button: \(closeFrame), window: \(app.frame)")
        attach(app, "M2-V03-review-L")
        app.buttons["quran-session-full-page"].tap()
        XCTAssertTrue(app.buttons["quran-session-show-tools"].waitForExistence(timeout: 5))
        XCTAssertFalse(advance.exists)
        attach(app, "M2-V03-full-page-L")
        app.buttons["quran-session-show-tools"].tap()
        XCTAssertTrue(advance.waitForExistence(timeout: 5))
        let flag = app.buttons["quran-session-hint"]
        XCTAssertEqual(flag.label, "تعثّرت"); flag.tap()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: advance)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed, advance.debugDescription)
        // Uncovering one ayah by hand keeps this page ayah by ayah.
        // Owner 19 Dec 2026: a tap uncovers one word, so the same spot is tapped until the whole ayah shows.
        let firstCovered = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "اكشف ")).firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let stageLabel = app.staticTexts["quran-session-stage"]
        for _ in 0..<40 where !stageLabel.label.contains("كشفت ١") { firstCovered.tap() }
        XCTAssertTrue(stageLabel.label.contains("كشفت ١"), stageLabel.label)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["quran-resume"].waitForExistence(timeout: 20)); app.buttons["quran-resume"].tap()
        XCTAssertTrue(advance.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["quran-session-stage"].label.contains("كشفت ١"), app.staticTexts["quran-session-stage"].label)
        attach(app, "M2-V03-revealed-L")
        // Revealing the last ayah opens grading by itself (owner 20 Oct: fewer taps per page).
        let grade = app.buttons["quran-coach-grade-needs"]
        for _ in 0..<40 {
            if grade.exists { break }
            if advance.label == "كشفت التالية" && advance.isEnabled { advance.tap() }
            _ = grade.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(grade.waitForExistence(timeout: 10), app.debugDescription); grade.tap()
        attach(app, "M2-V03-grade-L")
        // A grade moves on to the next page by itself.
        let nextPage = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@ AND enabled == true", "سمّعته كاملًا"), object: advance)
        XCTAssertEqual(XCTWaiter.wait(for: [nextPage], timeout: 12), .completed)
        app.buttons["quran-session-close"].tap()
        XCTAssertTrue(app.buttons["quran-session-save-partial"].waitForExistence(timeout: 5))
        app.buttons["quran-session-save-partial"].tap()
        XCTAssertTrue(app.staticTexts["quran-coverage-title"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["quran-resume"].waitForNonExistence(timeout: 6), app.buttons["quran-resume"].label)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["quran-begin"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.buttons["quran-resume"].exists, "No draft survives a partial save")
        app.terminate()
    }
    func testPartialExitWithOnlySlipKeepsDraftAndExplains() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-16T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        tapBegin(app)
        XCTAssertTrue(app.buttons["quran-session-advance"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["quran-session-full-page"].tap()
        app.buttons["quran-session-show-tools"].tap()
        let slip = app.buttons["quran-session-hint"]
        XCTAssertEqual(slip.label, "تعثّرت"); slip.tap()
        app.buttons["quran-session-close"].tap()
        let partial = app.buttons["quran-session-save-partial"]
        XCTAssertTrue(partial.waitForExistence(timeout: 5), app.debugDescription); partial.tap()
        let alert = app.alerts["لم تكتمل العملية"]
        XCTAssertTrue(alert.waitForExistence(timeout: 8), app.debugDescription)
        let explanation = alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "سهواتك باقية في المسودة")).firstMatch
        XCTAssertTrue(explanation.waitForExistence(timeout: 5), alert.debugDescription)
        alert.buttons["تمّ"].tap()
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["quran-resume"].waitForExistence(timeout: 20), app.debugDescription)
        app.terminate()
    }
    func testKeepingReviewDraftCancelsPendingAutomaticAdvance() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-16T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home",
            "MADAR_UI_QURAN_AUTO_ADVANCE_HOLD_MS": "8000"
        ]
        app.launch()
        tapBegin(app)
        let advance = app.buttons["quran-session-advance"]
        XCTAssertTrue(advance.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(advance.label, "سمّعته كاملًا")
        advance.tap()
        let grade = app.buttons["quran-coach-grade-needs"]
        XCTAssertTrue(grade.waitForExistence(timeout: 10), app.debugDescription)
        grade.tap()
        let selected = NSPredicate(format: "selected == true AND enabled == true")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: selected, object: grade)], timeout: 5), .completed)
        XCTAssertEqual(advance.label, "تابع", app.debugDescription)
        app.buttons["quran-session-close"].tap()
        let keep = app.buttons["quran-session-keep"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5), app.debugDescription)
        keep.tap()
        XCTAssertTrue(advance.waitForNonExistence(timeout: 5), app.debugDescription)
        let resume = app.buttons["quran-resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5), app.debugDescription)
        let reopened = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: advance)
        reopened.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [reopened], timeout: 8), .completed, app.debugDescription)
        resume.tap()
        XCTAssertTrue(grade.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(grade.isSelected, "The saved grade remains on the same page.")
    }
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
    /// Owner 20 Oct: review adapts to the page. A mastered, recent page is checked whole: one tap uncovers it and opens grading.
    func testMasteredPageIsCheckedWholeInOneTap() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-16T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        tapBegin(app)
        let advance = app.buttons["quran-session-advance"]
        let whole = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND label == %@", "سمّعته كاملًا"), object: advance)
        XCTAssertEqual(XCTWaiter.wait(for: [whole], timeout: 15), .completed, app.debugDescription)
        attach(app, "M2-V03-whole-check-L")
        advance.tap()
        XCTAssertTrue(app.buttons["quran-coach-grade-mastered"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "اكشف ")).count, 0, "the whole page is uncovered")
        attach(app, "M2-V03-whole-graded-L")
        // Owner 18 Dec 2026: on the uncovered page a tapped word logs a slip (the suggestion drops to «جيد»), a second tap takes it back.
        let stage = app.staticTexts["quran-session-stage"]
        XCTAssertTrue(stage.waitForExistence(timeout: 5)); XCTAssertTrue(stage.label.contains("بلا تعثّر"), stage.label)
        let slipped = NSPredicate(format: "label CONTAINS %@", "تعثّرت مرة")
        var point: XCUICoordinate?
        for y in stride(from: 0.30, through: 0.62, by: 0.04) where point == nil {
            let candidate = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)); candidate.tap()
            if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: slipped, object: stage)], timeout: 2) == .completed { point = candidate }
        }
        XCTAssertNotNil(point, stage.label)
        XCTAssertTrue(app.buttons["quran-coach-grade-good"].isSelected, "the suggested grade follows the slip")
        attach(app, "Q-1218-slip-on-word-L")
        point?.tap()
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "بلا تعثّر"), object: stage)
        XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: 5), .completed, stage.label)
        XCTAssertTrue(app.buttons["quran-coach-grade-mastered"].isSelected)
        app.terminate()
    }
    /// Owner 19 Dec 2026: a review is not all or nothing; after any graded face «اكتفِ هنا» records it and the rest stays due.
    func testReviewStopsAfterTheFirstGradedFace() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-16T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        tapBegin(app)
        let advance = app.buttons["quran-session-advance"]
        XCTAssertTrue(advance.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["quran-review-stop-here"].exists, "nothing graded yet")
        advance.tap()
        let stop = app.buttons["quran-review-stop-here"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(stop.label.contains("هذا الوجه"), stop.label)
        attach(app, "Q-1219-review-stop-here-L")
        stop.tap()
        XCTAssertTrue(app.descendants(matching: .any)["quran-home"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(advance.exists, "the session closed")
        app.terminate()
    }
    /// Owner 19 Dec 2026 («مرونة»): a review can start with a smaller amount in faces; once it is graded, «اكتفِ هنا» leads.
    func testReviewStartsWithAChosenAmountOfFaces() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-16T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        let amount = app.buttons["quran-review-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 20), app.debugDescription)
        let bar = app.tabBars.firstMatch
        for _ in 0..<4 where bar.exists && amount.frame.maxY > bar.frame.minY - 4 { app.swipeUp(velocity: .slow) }
        attach(app, "Q-1219-review-amount-home-L")
        amount.tap()
        let one = app.buttons["quran-review-amount-1"]
        XCTAssertTrue(one.waitForExistence(timeout: 5), app.debugDescription); one.tap()
        let status = app.staticTexts["quran-review-amount-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(status.label.contains("مقدارك"), status.label)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "المراجعة: وجه واحد من ")).firstMatch.exists, "the title names the chosen amount")
        app.buttons["quran-session-advance"].tap()
        let stop = app.buttons["quran-review-stop-here"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(status.label.hasPrefix("أتممت مقدارك"), status.label)
        attach(app, "Q-1219-review-amount-met-L")
        stop.tap()
        XCTAssertTrue(app.descendants(matching: .any)["quran-home"].waitForExistence(timeout: 10), app.debugDescription)
        app.terminate()
    }
    /// Owner 18 Dec 2026: holding a covered ayah peeks under the cover; the peek counts as one slip, which the grade then shows.
    func testHoldingACoveredAyahPeeksAndCountsAsASlip() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-16T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        tapBegin(app)
        let advance = app.buttons["quran-session-advance"]
        let whole = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND label == %@", "سمّعته كاملًا"), object: advance)
        XCTAssertEqual(XCTWaiter.wait(for: [whole], timeout: 15), .completed, app.debugDescription)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).press(forDuration: 1.2)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: advance)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        advance.tap()
        let stage = app.staticTexts["quran-session-stage"]
        let slipped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "تعثّرت مرة"), object: stage)
        XCTAssertEqual(XCTWaiter.wait(for: [slipped], timeout: 10), .completed, stage.label)
        XCTAssertTrue(app.buttons["quran-coach-grade-good"].isSelected)
        app.terminate()
    }
    /// Owner 19 Dec 2026 («كشف الآيات سيء»): a tap on a covered ayah uncovers one word; the ayah counts as revealed only
    /// once its last word shows, so it takes several taps on the same spot.
    func testTappingACoveredAyahUncoversItWordByWord() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-16T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        tapBegin(app)
        XCTAssertTrue(app.buttons["quran-session-advance"].waitForExistence(timeout: 15), app.debugDescription)
        let covered = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "اكشف "))
        let before = covered.count
        XCTAssertGreaterThan(before, 1, app.debugDescription)
        let window = app.windows.firstMatch
        var taps = 0
        for y in stride(from: 0.30, through: 0.60, by: 0.05) where covered.count == before {
            let point = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y))
            for _ in 0..<40 where covered.count == before {
                point.tap(); taps += 1
                if taps == 3 { attach(app, "Q-1219-word-by-word-L") }
            }
            if covered.count == before { taps = 0 }
        }
        XCTAssertEqual(covered.count, before - 1, "one ayah uncovered after \(taps) taps")
        XCTAssertGreaterThan(taps, 1, "a single tap must uncover only a word")
        app.terminate()
    }
    /// Owner 20 Oct: a finger dragged down the covered page uncovers every ayah it crosses, no button needed.
    func testDraggingAcrossTheCoveredPageRevealsAyahs() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-16T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        tapBegin(app)
        XCTAssertTrue(app.buttons["quran-session-advance"].waitForExistence(timeout: 15), app.debugDescription)
        let covered = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "اكشف "))
        let before = covered.count
        XCTAssertGreaterThan(before, 2, app.debugDescription)
        attach(app, "M2-V03-drag-before-L")
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)), end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 260, thenHoldForDuration: 0.3)
        let fewer = XCTNSPredicateExpectation(predicate: NSPredicate(block: { _, _ in covered.count <= before - 2 }), object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [fewer], timeout: 10), .completed, "before \(before), after \(covered.count)")
        XCTAssertTrue(app.staticTexts["quran-session-stage"].label.contains("كشفت"), app.staticTexts["quran-session-stage"].label)
        attach(app, "M2-V03-drag-after-L")
        // OR-19: a sideways swipe anywhere on the page reveals the next covered ayah.
        let afterDrag = covered.count
        let left = window.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.45)), right = window.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.46))
        left.press(forDuration: 0.05, thenDragTo: right, withVelocity: 900, thenHoldForDuration: 0.1)
        let one = XCTNSPredicateExpectation(predicate: NSPredicate(block: { _, _ in covered.count == afterDrag - 1 }), object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [one], timeout: 10), .completed, "after drag \(afterDrag), after swipe \(covered.count)")
        attach(app, "M2-V03-swipe-after-L")
    }

    func testQuietFullPageInDarkAtDefaultSize() {
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "dark", "MADAR_UI_NOW": "2026-10-16T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        tapBegin(app)
        XCTAssertTrue(app.buttons["quran-session-full-page"].waitForExistence(timeout: 15)); app.buttons["quran-session-full-page"].tap()
        XCTAssertTrue(app.buttons["quran-session-show-tools"].waitForExistence(timeout: 5))
        attach(app, "M2-V03-full-page-dark-L")
        app.terminate()
    }
    /// «ابدأ» can sit under the floating tab bar at the end of the home: scroll it above the bar before tapping.
    private func tapBegin(_ app: XCUIApplication) {
        let begin = app.buttons["quran-begin"]
        XCTAssertTrue(begin.waitForExistence(timeout: 20), app.debugDescription)
        let bar = app.tabBars.firstMatch
        for _ in 0..<4 where bar.exists && begin.frame.maxY > bar.frame.minY - 4 { app.swipeUp(velocity: .slow) }
        begin.tap()
    }
}
