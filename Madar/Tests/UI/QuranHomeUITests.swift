import XCTest

@MainActor final class QuranHomeUITests: XCTestCase {
    func testHomeReadFailureKeepsRetryAvailableUntilPageLoads() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home",
            "MADAR_UI_QURAN_HOME_READ_FAILURE_ONCE": "1"]
        app.launch()
        let retry = app.buttons["quran-home-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(app.staticTexts["quran-coverage-title"].exists)
        attach(app, "quran-home-read-retry")
        retry.tap()
        XCTAssertTrue(app.staticTexts["quran-coverage-title"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertFalse(retry.exists)
    }

    // FB-33 (owner): the old Quran home tests were deleted on 23 Nov 2026; the features they covered are gone.
    func testUnreadableDraftDoesNotBlockQuranHome() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "malformedDraft"]
        app.launch()
        XCTAssertTrue(app.staticTexts["quran-unreadable-draft-notice"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.staticTexts["quran-coverage-title"].exists, app.debugDescription)
        XCTAssertFalse(app.buttons["quran-home-retry"].exists, app.debugDescription)
        XCTAssertTrue(app.buttons["quran-hide-unreadable-drafts"].exists, app.debugDescription)
        attach(app, "M2-V01-unreadable-draft-recovery-L")
        app.buttons["quran-hide-unreadable-drafts"].tap()
        let confirm = app.alerts.buttons.matching(identifier: "quran-confirm-hide-unreadable-drafts").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        attach(app, "M2-V01-unreadable-draft-confirm-L")
        confirm.tap()
        XCTAssertFalse(app.staticTexts["quran-unreadable-draft-notice"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(app.staticTexts["quran-coverage-title"].exists, app.debugDescription)
        app.terminate()
    }

    func testHomeLevelsDetailsAndDraftResumeAtDefaultSize() throws {
        continueAfterFailure = false
        let app = XCUIApplication(), store = UUID().uuidString
        app.launchEnvironment = ["MADAR_UI_STORE_ID": store, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        XCTAssertTrue(app.staticTexts["quran-coverage-title"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["quran-begin"].exists)
        for level in ["simple", "medium", "deep", "max"] {
            let option = app.buttons["quran-level-hifz-" + level]
            XCTAssertFalse(option.label.contains("×"), option.label)
            // Owner 19 Dec 2026: amounts are faces and quarters, never «صفحة» or lines.
            XCTAssertTrue(option.label.contains("وجه") || option.label.contains("آي"), option.label)
            XCTAssertFalse(option.label.contains("صفح") || option.label.contains("سطر"), option.label)
        }
        let coverageLabel = app.staticTexts["quran-coverage-label"]
        let hadith = app.buttons["quran-coverage-hadith"]
        XCTAssertLessThan(hadith.frame.maxY, coverageLabel.frame.minY)
        let countFrame = app.staticTexts["quran-coverage-title"].frame
        XCTAssertGreaterThan(countFrame.minY, coverageLabel.frame.maxY)
        XCTAssertLessThanOrEqual(countFrame.minY - coverageLabel.frame.maxY, 7)
        XCTAssertTrue(hadith.label.contains("يُقال لصاحب القرآن"))
        XCTAssertTrue(hadith.label.contains("فإن منزلك عند آخر آية تقرؤها"))
        attach(app, "M2-V01-home-L")
        app.swipeUp()
        XCTAssertTrue(app.otherElements["quran-log14"].exists)
        attach(app, "M2-V01-home-scrolled-L")
        app.swipeDown()
        let coverageBeforeHadith = app.staticTexts["quran-coverage-title"].label
        app.buttons["quran-coverage-hadith"].tap()
        XCTAssertTrue(app.staticTexts["quran-hadith-text"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["quran-hadith-text"].label.contains("فإن منزلك عند آخر آية تقرؤها"))
        XCTAssertTrue(app.staticTexts["quran-hadith-source"].label.contains("١٤٦٤"))
        attach(app, "M2-V01-hadith-L")
        app.buttons["quran-hadith-close"].tap()
        XCTAssertEqual(app.staticTexts["quran-coverage-title"].label, coverageBeforeHadith)
        XCTAssertTrue(app.buttons["quran-begin"].exists)
        app.buttons["quran-step-hifz"].tap()
        XCTAssertTrue(app.buttons["إغلاق"].waitForExistence(timeout: 5)); app.buttons["إغلاق"].tap()
        let deep = app.buttons["quran-level-hifz-deep"]; deep.tap()
        waitSelected(app.buttons["quran-level-hifz-deep"])
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["quran-level-hifz-deep"].waitForExistence(timeout: 20)); waitSelected(app.buttons["quran-level-hifz-deep"])
        app.buttons["quran-level-hifz-medium"].tap()
        let begin = app.buttons["quran-begin"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: begin)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
        begin.tap()
        XCTAssertTrue(app.buttons["quran-session-advance"].waitForExistence(timeout: 15), app.debugDescription)
        app.terminate(); app.launch()
        let resume = app.buttons["quran-resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 20), app.debugDescription)
        let capture = XCTAttachment(screenshot: app.screenshot()); capture.name = "M2-improve-resume-L"; capture.lifetime = .keepAlways; add(capture)
        resume.tap()
        XCTAssertTrue(app.buttons["quran-session-advance"].waitForExistence(timeout: 15))
        app.terminate()
    }
    /// Owner 20 Oct: the day is flexible; a later open step starts directly from its sheet.
    func testLaterStepStartsOutOfOrderFromItsSheet() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        XCTAssertTrue(app.buttons["quran-begin"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["quran-step-hifz"].exists, app.debugDescription)
        let later = app.buttons["quran-step-review"], laterID = later.identifier
        XCTAssertTrue(later.waitForExistence(timeout: 5), app.debugDescription)
        if !later.isHittable { app.swipeUp(velocity: .slow) }
        later.tap()
        let start = app.buttons["quran-step-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5), "\(laterID) " + app.debugDescription)
        XCTAssertEqual(start.label, "ابدأ بها الآن", "review must be a later step than hifz here")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "M2-V01-step-start-L"; shot.lifetime = .keepAlways; add(shot)
        start.tap()
        XCTAssertTrue(app.buttons["quran-session-advance"].waitForExistence(timeout: 15), app.debugDescription)
        app.terminate()
    }

    /// FB-33: «تفسير الورد» opens the mushaf on the wird's first ayah, lit, with its Saadi tafsir in the sheet.
    func testDailyWirdTafsirOpensOnItsAyah() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "reference"]
        app.launch()
        let referenceButton = app.buttons["quran-step-reference-hifz"]
        XCTAssertTrue(referenceButton.waitForExistence(timeout: 20), app.debugDescription)
        referenceButton.tap()
        XCTAssertTrue(app.descendants(matching: .any)["quran-mushaf-page"].waitForExistence(timeout: 15), app.debugDescription)
        let tafsir = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "quran-tafsir-text-")).firstMatch
        XCTAssertTrue(tafsir.waitForExistence(timeout: 10), app.debugDescription)
        let heading = app.descendants(matching: .any)["quran-tafsir-ayah-title"]
        let title = heading.label
        app.buttons["quran-tafsir-next"].tap()
        XCTAssertNotEqual(heading.label, title)
        app.buttons["quran-tafsir-close"].tap()
        XCTAssertFalse(heading.waitForExistence(timeout: 2))
        app.terminate()
    }

    func testOptionalTimedSessionKeepsWholeWirdAndResumesDraft() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "reference"]
        app.launch()

        XCTAssertTrue(app.buttons["quran-begin"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["quran-finish-whole"].exists, app.debugDescription)
        let timedStart = app.buttons["quran-timed-start"]
        XCTAssertTrue(timedStart.waitForExistence(timeout: 5), app.debugDescription)
        timedStart.tap()
        let fiveMinutes = app.buttons["quran-timed-5"]
        XCTAssertTrue(fiveMinutes.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["quran-timed-10"].exists, app.debugDescription)
        XCTAssertTrue(app.buttons["quran-timed-20"].exists, app.debugDescription)
        fiveMinutes.tap()

        let goal = app.descendants(matching: .any)["quran-timed-session-goal"].firstMatch
        XCTAssertTrue(goal.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(goal.label.contains("الورد كاملًا"), goal.label)
        XCTAssertTrue(app.buttons["quran-session-advance"].exists, app.debugDescription)

        app.buttons["quran-session-close"].tap()
        let keepDraft = app.buttons["quran-session-keep"]
        XCTAssertTrue(keepDraft.waitForExistence(timeout: 5), app.debugDescription)
        keepDraft.tap()
        let resume = app.buttons["quran-resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 10), app.debugDescription)
        resume.tap()
        XCTAssertTrue(goal.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["quran-session-advance"].exists, app.debugDescription)
        app.terminate()
    }

    func testWirdBridgePrecedesNewPortionAndOffersContinueOrStop() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        let begin = app.buttons["quran-begin"]
        XCTAssertTrue(begin.waitForExistence(timeout: 20), app.debugDescription)
        begin.tap()

        let advance = app.buttons["quran-session-advance"]
        XCTAssertTrue(advance.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(advance.label, "ابدأ الورد", "the prior portion must be recited before today's wird")
        advance.tap()
        XCTAssertTrue(advance.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(advance.label, "أنهِ وسجّل", "the newly planned passage becomes the active step after the bridge")
        advance.tap()

        let continueNext = app.buttons.matching(identifier: "quran-continue-next-step").firstMatch
        XCTAssertTrue(continueNext.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(continueNext.label.hasPrefix("تابع "), continueNext.label)
        let stop = app.buttons.matching(identifier: "quran-stop-after-step").firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(stop.label, "اكتفِ الآن")
        attach(app, "Quran-wird-continuation-L")
        stop.tap()
        XCTAssertTrue(app.descendants(matching: .any)["quran-day-close"].waitForExistence(timeout: 10), app.debugDescription)
        app.terminate()
    }

    func testWirdSessionContinueStartsTheActualNextReviewStepWithItsOwnAssessment() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        let begin = app.buttons["quran-begin"]
        XCTAssertTrue(begin.waitForExistence(timeout: 20), app.debugDescription)
        begin.tap()

        let advance = app.buttons["quran-session-advance"]
        XCTAssertTrue(advance.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(advance.label, "ابدأ الورد")
        advance.tap()
        XCTAssertTrue(waitLabel(advance, "أنهِ وسجّل"), app.debugDescription)

        let needsGrade = app.buttons["quran-coach-grade-needs"]
        XCTAssertTrue(needsGrade.waitForExistence(timeout: 5), app.debugDescription)
        needsGrade.tap()
        let selectedGrade = NSPredicate(format: "selected == true AND enabled == true")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: selectedGrade, object: needsGrade)], timeout: 5), .completed)
        let readyToCommit = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: advance)
        XCTAssertEqual(XCTWaiter.wait(for: [readyToCommit], timeout: 8), .completed, advance.debugDescription)
        advance.tap()

        let continueNext = app.buttons.matching(identifier: "quran-continue-next-step").firstMatch
        XCTAssertTrue(continueNext.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(continueNext.label, "تابع المراجعة", "Continue must name the actual next step from the Quran schedule.")
        continueNext.tap()

        let reviewHint = app.buttons["quran-session-hint"]
        let reviewStarted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "تعثّرت"), object: reviewHint)
        XCTAssertEqual(XCTWaiter.wait(for: [reviewStarted], timeout: 15), .completed, app.debugDescription)
        XCTAssertFalse(app.buttons["quran-coach-grade-needs"].exists,
                       "The completed hifz assessment must not be carried into the new review draft.")
        app.terminate()
    }

    func testWholeWirdCompletionOffersTheActualFollowingStep() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        let finishWhole = app.buttons["quran-finish-whole"]
        XCTAssertTrue(finishWhole.waitForExistence(timeout: 20), app.debugDescription)
        finishWhole.tap()
        let grade = app.buttons["متقن"]
        XCTAssertTrue(grade.waitForExistence(timeout: 5), app.debugDescription)
        grade.tap()

        let continueNext = app.buttons.matching(identifier: "quran-continue-next-step").firstMatch
        XCTAssertTrue(continueNext.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(continueNext.label, "تابع المراجعة", "The home action must offer the next scheduled Quran step.")
        continueNext.tap()
        XCTAssertTrue(app.buttons["quran-session-advance"].waitForExistence(timeout: 15), app.debugDescription)
        app.terminate()
    }

    func testTwoPageBridgeCanBeReadAcrossBothPagesWithoutShowingGrades() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "bridgeBoundary"]
        app.launch()
        let begin = app.buttons["quran-begin"]
        XCTAssertTrue(begin.waitForExistence(timeout: 20), app.debugDescription)
        begin.tap()

        let advance = app.buttons["quran-session-advance"]
        XCTAssertTrue(advance.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(advance.label, "ابدأ الورد")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "ربط ورد أمس")).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        let linkPreview = app.staticTexts["quran-coach-link-preview"]
        XCTAssertTrue(linkPreview.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(linkPreview.label.contains("آخر آيتين"), linkPreview.label)
        XCTAssertTrue(linkPreview.label.contains("أول آية"), linkPreview.label)
        let pager = app.descendants(matching: .any)["quran-bridge-page-controls"]
        XCTAssertTrue(pager.waitForExistence(timeout: 10), app.debugDescription)
        let progress = app.staticTexts["quran-bridge-page-progress"]
        let firstPage = progress.label
        XCTAssertTrue(firstPage.contains("من"), firstPage)
        XCTAssertEqual(app.buttons.matching(identifier: "quran-coach-grade-mastered").count, 0)
        attach(app, "Quran-bridge-electronic-page1-L")

        app.buttons["quran-bridge-page-next"].tap()
        XCTAssertTrue(waitLabel(progress, "الوجه ٢ من ٢"), app.debugDescription)
        XCTAssertNotEqual(progress.label, firstPage, "The complete bridge spans both adjoining mushaf pages.")
        attach(app, "Quran-bridge-electronic-page2-L")
        app.terminate()
    }

    func testPaperBridgeNamesItsFullTwoPageRange() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "bridgeBoundary"]
        app.launch()
        let begin = app.buttons["quran-begin"]
        XCTAssertTrue(begin.waitForExistence(timeout: 20), app.debugDescription)
        let mode = app.buttons["quran-mushaf-mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5), app.debugDescription)
        mode.tap()
        XCTAssertTrue(waitLabel(mode, "معي مصحف ورقي"), app.debugDescription)
        begin.tap()

        XCTAssertTrue(app.descendants(matching: .any)["quran-paper-session-card"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["ورد أمس من مصحفك"].exists, app.debugDescription)
        let pageRange = app.staticTexts.matching(identifier: "quran-paper-pages").firstMatch
        XCTAssertTrue(pageRange.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(pageRange.label.contains("الوجهان"), pageRange.label)
        XCTAssertTrue(pageRange.label.contains("٢") && pageRange.label.contains("٣"), pageRange.label)
        let linkReference = app.staticTexts["quran-paper-bridge-link"]
        XCTAssertTrue(linkReference.waitForExistence(timeout: 5), app.debugDescription)
        attach(app, "Quran-bridge-paper-two-page-L")
        XCTAssertTrue(linkReference.label.contains("آخر ما حُفظ"), linkReference.label)
        XCTAssertTrue(linkReference.label.contains("أول الورد الجديد"), linkReference.label)
        XCTAssertEqual(app.buttons["quran-session-advance"].label, "ابدأ الورد")
        app.terminate()
    }

    func testFailedNextStepStartLeavesDayCloseInsteadOfDeletedSessionControls() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home",
            "MADAR_UI_QURAN_NEXT_STEP_START_FAILURE_ONCE": "1", "MADAR_UI_QURAN_KHATMA_PENDING_ON_START": "1"]
        app.launch()
        let begin = app.buttons["quran-begin"]
        XCTAssertTrue(begin.waitForExistence(timeout: 20), app.debugDescription)
        begin.tap()

        let advance = app.buttons["quran-session-advance"]
        XCTAssertTrue(advance.waitForExistence(timeout: 15), app.debugDescription)
        advance.tap()
        XCTAssertTrue(waitLabel(advance, "أنهِ وسجّل"), app.debugDescription)
        advance.tap()
        let continueNext = app.buttons.matching(identifier: "quran-continue-next-step").firstMatch
        XCTAssertTrue(continueNext.waitForExistence(timeout: 15), app.debugDescription)
        continueNext.tap()

        let dayClose = app.descendants(matching: .any)["quran-day-close"]
        XCTAssertTrue(dayClose.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.alerts["لم تكتمل العملية"].waitForExistence(timeout: 5), app.debugDescription)
        app.alerts.buttons["تمّ"].tap()
        XCTAssertTrue(app.buttons["quran-day-close-back"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["quran-session-advance"].exists, "The committed draft's controls must not remain visible after a failed start.")
        app.buttons["quran-day-close-back"].tap()
        XCTAssertTrue(app.staticTexts["quran-khatma-moment-message"].waitForExistence(timeout: 10),
                      "A khatma event carried into this step remains available at the end of the continuation path.\n\(app.debugDescription)")
        app.terminate()
    }

    func testFinishWholeAtEndOfPathShowsTheKhatmaMoment() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "khatmaStart"]
        app.launch()
        let finishWhole = app.buttons["quran-finish-whole"]
        XCTAssertTrue(finishWhole.waitForExistence(timeout: 20), app.debugDescription)
        finishWhole.tap()
        let grade = app.buttons["متقن"]
        XCTAssertTrue(grade.waitForExistence(timeout: 5), app.debugDescription)
        grade.tap()

        let continueNext = app.buttons.matching(identifier: "quran-continue-next-step").firstMatch
        XCTAssertTrue(continueNext.waitForExistence(timeout: 15), app.debugDescription)
        let stop = app.buttons.matching(identifier: "quran-stop-after-step").firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5), app.debugDescription)
        attach(app, "Quran-whole-completion-choice-L")
        stop.tap()
        XCTAssertTrue(app.buttons["quran-day-close-back"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["quran-day-close-back"].tap()
        XCTAssertTrue(app.staticTexts["quran-khatma-moment-message"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["quran-khatma-moment-dismiss"].exists, app.debugDescription)
        attach(app, "Quran-khatma-moment-L")
        app.terminate()
    }

    func testFirstUseCanOpenMushafBeforeSettingUpPlan() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_MIHBARA_FIXTURE": "empty",
            "MADAR_UI_START_TAB": "quran", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light"]
        app.launch()

        let startPlan = app.buttons["quran-start-plan"]
        XCTAssertTrue(startPlan.waitForExistence(timeout: 15), app.debugDescription)
        let mushaf = app.buttons["quran-tool-mushaf"]
        XCTAssertTrue(mushaf.isHittable, app.debugDescription)
        XCTAssertLessThan(mushaf.frame.maxY, startPlan.frame.minY)
        attach(app, "quran-first-use-mushaf-entry-L")

        mushaf.tap()
        XCTAssertTrue(app.descendants(matching: .any)["quran-mushaf-page"].waitForExistence(timeout: 15), app.debugDescription)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let number = app.staticTexts["quran-mushaf-number"]
        XCTAssertTrue(number.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(number.label, "الوجه ١")
        app.buttons["quran-mushaf-close"].tap()
        XCTAssertTrue(startPlan.waitForExistence(timeout: 10), app.debugDescription)
        app.terminate()
    }

    func testFirstUseShowsPlanActionWithoutZeroStreakOrDepthControls() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_MIHBARA_FIXTURE": "empty", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light"]
        app.launch()
        if app.buttons["first-run-skip"].waitForExistence(timeout: 2) { app.buttons["first-run-skip"].tap() }
        let start = app.buttons["first-run-continue"]
        if start.waitForExistence(timeout: 2) { start.tap(); if start.exists && start.isHittable { start.tap() } }
        // The room bar is the system tab bar now, so it is found by identifier whatever its element type.
        let tabBar = app.descendants(matching: .any)["fixed-tab-bar"].firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10), app.debugDescription)
        for title in ["البهو", "العادات", "القرآن", "المال", "المحبرة"] {
            XCTAssertTrue(tabBar.buttons[title].waitForExistence(timeout: 5), "Missing native destination: \(title)\n\(app.debugDescription)")
        }
        let notes = app.buttons["tab-notes"]
        XCTAssertTrue(notes.waitForExistence(timeout: 5), "Notes must stay directly reachable.\n\(app.debugDescription)")
        let tabsShot = XCTAttachment(screenshot: app.screenshot()); tabsShot.name = "M0-native-glass-room-shortcuts-L"; tabsShot.lifetime = .keepAlways; add(tabsShot)
        notes.tap()
        XCTAssertTrue(app.descendants(matching: .any)["notes-tab"].waitForExistence(timeout: 8), app.debugDescription)
        app.buttons["tab-money"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["money-home"].waitForExistence(timeout: 10), app.debugDescription)
        let moneyShot = XCTAttachment(screenshot: app.screenshot()); moneyShot.name = "M0-native-glass-money-active-L"; moneyShot.lifetime = .keepAlways; add(moneyShot)
        app.buttons["tab-mihbara"].tap()
        XCTAssertTrue(app.buttons["mihbara-add-paper"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["tab-quran"].tap()
        XCTAssertTrue(app.buttons["quran-start-plan"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["quran-streak"].exists)
        XCTAssertFalse(app.buttons["quran-level-hifz-medium"].exists)
        XCTAssertFalse(app.buttons["quran-level-review-medium"].exists)
        attach(app, "UX-09-first-use-L")
        app.buttons["quran-start-plan"].tap()
        XCTAssertTrue(app.staticTexts["quran-setup-title"].waitForExistence(timeout: 10), app.debugDescription)
        for _ in 0..<5 { let next = app.buttons["quran-setup-next"]; XCTAssertTrue(next.waitForExistence(timeout: 5)); next.tap() }
        XCTAssertTrue(app.buttons["quran-open-plan"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["quran-streak"].exists)
        XCTAssertTrue(app.buttons["quran-level-hifz-medium"].exists)
        attach(app, "UX-09-new-plan-L")
        app.buttons["quran-open-plan"].tap()
        XCTAssertTrue(app.staticTexts["quran-plan-forecast"].waitForExistence(timeout: 10))
    }

    /// «معي مصحفي» (owner, 4 Dec 2026): one tap on the book in the header. In paper mode «المصحف» and the session say where
    /// to read (surah, ayahs, page, juz) and draw no mushaf; tapping the book again brings the app's mushaf back.
    func testPaperMushafModeShowsWhereToReadAndTogglesBack() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home"]
        app.launch()
        let toggle = app.buttons["quran-mushaf-mode"]
        XCTAssertTrue(app.buttons["quran-begin"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(toggle.label, "المصحف مفتوح في التطبيق")
        toggle.tap()
        XCTAssertTrue(waitLabel(toggle, "معي مصحف ورقي"), app.debugDescription)
        attach(app, "quran-paper-mode-header-L")

        let mushafTool = app.buttons["quran-tool-mushaf"]
        for _ in 0..<4 where !mushafTool.isHittable { app.swipeUp(velocity: .slow) }
        mushafTool.tap()
        let card = app.descendants(matching: .any)["quran-paper-card"]
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "quran-paper-pages").firstMatch.label.hasPrefix("الوجه"), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "quran-paper-juz").firstMatch.label.contains("الجزء"), app.debugDescription)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "quran-paper-surah-")).firstMatch.exists, app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["quran-mushaf-page"].exists, "paper mode draws no mushaf page")
        attach(app, "quran-paper-mode-card-L")
        app.buttons["quran-paper-close"].tap()
        XCTAssertFalse(card.waitForExistence(timeout: 2))

        // The session keeps its steps and grades, with the passage named instead of the page drawn.
        for _ in 0..<4 where !app.buttons["quran-begin"].isHittable { app.swipeDown(velocity: .slow) }
        app.buttons["quran-begin"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["quran-paper-session-card"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["ورد أمس من مصحفك"].exists, app.debugDescription)
        XCTAssertEqual(app.buttons["quran-session-advance"].label, "ابدأ الورد", "the bridge stays a reference in paper mode and does not complete today's hifz")
        XCTAssertFalse(app.buttons["quran-session-full-page"].exists, app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["quran-mushaf-page"].exists, "paper mode must not draw app Mushaf text")
        app.buttons["quran-session-close"].tap()
        let keep = app.buttons["quran-session-keep"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5), app.debugDescription)
        keep.tap()

        XCTAssertTrue(toggle.waitForExistence(timeout: 10), app.debugDescription)
        for _ in 0..<4 where !toggle.isHittable { app.swipeDown(velocity: .slow) }
        toggle.tap()
        XCTAssertTrue(waitLabel(toggle, "المصحف مفتوح في التطبيق"), app.debugDescription)
        for _ in 0..<4 where !mushafTool.isHittable { app.swipeUp(velocity: .slow) }
        mushafTool.tap()
        XCTAssertTrue(app.descendants(matching: .any)["quran-mushaf-page"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(card.exists)
        app.terminate()
    }

    private func waitLabel(_ element: XCUIElement, _ label: String) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: 8) == .completed
    }

    private func waitSelected(_ button: XCUIElement) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "محدد"), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed)
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
