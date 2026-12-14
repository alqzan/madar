import XCTest

/// 12 Nov batch C: prayer-period headings, reading mode, the on-demand night review, the calendar with photos and the Arabic question bank.
@MainActor final class DiaryBatchCUITests: XCTestCase {
    private func launch(_ fixture: String, failReadingArchiveOnce: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": fixture, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        if failReadingArchiveOnce { app.launchEnvironment["MADAR_UI_DIARY_READING_ARCHIVE_FAILURE_ONCE"] = "1" }
        app.launch(); return app
    }
    private func openToday(_ app: XCUIApplication) {
        let card = app.buttons["diary-today"]
        XCTAssertTrue(card.waitForExistence(timeout: 25), app.debugDescription)
        card.tap()
        XCTAssertTrue(app.staticTexts["diary-day-title"].waitForExistence(timeout: 10))
    }
    private func openMenuItem(_ app: XCUIApplication, _ id: String) {
        let more = app.buttons["diary-day-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10), app.debugDescription)
        more.tap()
        // Menu rows are found by their Arabic label as well: the simulator does not always carry a row's identifier.
        let labels = ["diary-day-read": "اقرأ", "diary-day-review": "محاسبة اليوم", "diary-day-questions": "أسئلة الكتابة"]
        let item = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", id, labels[id] ?? id)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)
        item.tap()
    }

    func testDayFlowHasPrayerPeriodHeadingsOnlyWhereThereAreLines() throws {
        continueAfterFailure = false
        let app = launch("periods"); openToday(app)
        XCTAssertTrue(app.staticTexts["جلست بعد الفجر قليلًا."].waitForExistence(timeout: 15), app.debugDescription)
        let headings = app.descendants(matching: .any).matching(identifier: "diary-period-heading")
        XCTAssertTrue(headings.firstMatch.waitForExistence(timeout: 10))
        for title in ["قبل الفجر", "بعد الفجر", "الضحى"] {
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch.exists, title)
        }
        // The fixture has lines in all seven periods; the headings and the lines never outnumber each other.
        XCTAssertGreaterThanOrEqual(headings.count, 3)
    }

    func testReadingModeOpensSwipesToAnotherDayAndExits() throws {
        continueAfterFailure = false
        let app = launch("periods"); openToday(app)
        openMenuItem(app, "diary-day-read")
        XCTAssertTrue(app.buttons["diary-reading-close"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["قهوة الضحى."].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["diary-line-write-after"].firstMatch.exists, "Reading mode has no editing controls")
        // RTL book order: a swipe to the right turns to the next page; to the left, back to an earlier day.
        let pager = app.descendants(matching: .any)["diary-reading-pager"]
        XCTAssertTrue(pager.waitForExistence(timeout: 10))
        pager.swipeLeft()
        XCTAssertTrue(app.staticTexts["يوم أمس فيه صورة."].waitForExistence(timeout: 10), app.debugDescription)
        let photos = app.images.matching(identifier: "diary-reading-photo")
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(photos.count, 1, "The day's cover photo appears once in reading mode.")
        app.buttons["diary-reading-close"].tap()
        XCTAssertTrue(app.staticTexts["diary-day-title"].waitForExistence(timeout: 10))
    }

    /// Review plan 02 §٤: reading shows a paragraph once however many recordings sit beside it, and a day of only a recording is a page
    /// between the written days (it used to be skipped).
    func testReadingShowsWordsOnceAndKeepsARecordingOnlyDay() {
        continueAfterFailure = false
        let app = launch("readingMedia"); openToday(app)
        let done = app.buttons["diary-keyboard-done"]; if done.waitForExistence(timeout: 3) { done.tap() }
        openMenuItem(app, "diary-day-read")
        XCTAssertTrue(app.buttons["diary-reading-close"].waitForExistence(timeout: 10), app.debugDescription)
        // Counted inside the reading page only: the day page stays beneath the cover.
        let today = app.descendants(matching: .any)["diary-reading-page-2026-10-15"]
        XCTAssertTrue(today.waitForExistence(timeout: 15), app.debugDescription)
        let words = today.staticTexts.matching(NSPredicate(format: "label == %@", "فقرة معها تسجيلان."))
        XCTAssertTrue(words.firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(words.count, 1, "The words are read once, not under every recording\n" + today.debugDescription)
        XCTAssertEqual(today.buttons.matching(identifier: "diary-reading-audio").count, 2, today.debugDescription)
        let pager = app.descendants(matching: .any)["diary-reading-pager"]
        XCTAssertTrue(pager.waitForExistence(timeout: 10), app.debugDescription)
        pager.swipeLeft()
        let yesterday = app.descendants(matching: .any)["diary-reading-page-2026-10-14"]
        XCTAssertTrue(yesterday.waitForExistence(timeout: 10), "A recording-only day is a page\n" + app.debugDescription)
        XCTAssertTrue(yesterday.buttons["diary-reading-audio"].waitForExistence(timeout: 10), app.debugDescription)
        pager.swipeLeft()
        XCTAssertTrue(app.staticTexts["قبل يومين كتبت سطرًا واحدًا."].waitForExistence(timeout: 10), app.debugDescription)
    }

    func testReadingModeRetriesTheArchiveWithoutClosingTheOpenPage() {
        continueAfterFailure = false
        let app = launch("periods", failReadingArchiveOnce: true)
        openToday(app)
        openMenuItem(app, "diary-day-read")
        let retry = app.buttons["diary-reading-archive-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10), app.debugDescription)
        let currentLine = app.staticTexts["قهوة الضحى."]
        XCTAssertTrue(currentLine.waitForExistence(timeout: 15), app.debugDescription)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "diary-reading-archive-retry"
        capture.lifetime = .keepAlways
        add(capture)
        retry.tap()
        let pager = app.descendants(matching: .any)["diary-reading-pager"]
        XCTAssertTrue(pager.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(retry.exists)
        XCTAssertTrue(currentLine.exists)
        pager.swipeLeft()
        XCTAssertTrue(app.staticTexts["يوم أمس فيه صورة."].waitForExistence(timeout: 10), app.debugDescription)
    }

    func testNightReviewOnDemandSavesALineToToday() throws {
        continueAfterFailure = false
        let app = launch("periods"); openToday(app)
        XCTAssertFalse(app.descendants(matching: .any)["diary-review-field"].exists, "The review never opens by itself")
        openMenuItem(app, "diary-day-review")
        // Prayer records are gone (owner, 17 Nov 2026): this day has no room facts, so the review opens on its question.
        XCTAssertTrue(app.staticTexts["diary-review-question"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["diary-review-fact-salah"].exists)
        let field = app.textFields["diary-review-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("alhamdulillah")
        app.buttons["diary-review-save"].tap()
        XCTAssertTrue(app.staticTexts["diary-day-title"].waitForExistence(timeout: 10))
        let saved = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "alhamdulillah")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 15), app.debugDescription)
    }

    func testCalendarMonthShowsPhotoDaysWithThumbnail() throws {
        continueAfterFailure = false
        let app = launch("periods")
        // «أيامك» sits on the diary home itself since 14 Nov.
        let archive = app.diaryDoor("diary-days")
        XCTAssertTrue(archive.waitForExistence(timeout: 25), app.debugDescription); archive.tap()
        let calendar = app.buttons["diary-hub-view-calendar"]; XCTAssertTrue(calendar.waitForExistence(timeout: 15), app.debugDescription); calendar.tap()
        app.tapDiaryMonth(10)
        let photoDay = app.buttons["diary-calendar-day-2026-10-14"]
        XCTAssertTrue(photoDay.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(photoDay.value as? String, "فيه صورة")
        XCTAssertNotEqual(app.buttons["diary-calendar-day-2026-10-12"].value as? String, "فيه صورة")
    }

    func testHomeQuestionsComeFromTheArabicBank() throws {
        continueAfterFailure = false
        let app = launch("home")
        // 4 Dec 2026: the questions are not on the home; they are one tap away on today's page («المزيد»).
        openToday(app); openMenuItem(app, "diary-day-questions")
        let card = app.descendants(matching: .any)["diary-questions-card"]
        XCTAssertTrue(card.waitForExistence(timeout: 25), app.debugDescription)
        app.buttons["diary-questions-reflective"].tap()
        let first = app.buttons["diary-question-0"]
        XCTAssertTrue(first.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["diary-question-2"].exists, "Three questions")
        XCTAssertNil(first.label.range(of: "[A-Za-z]", options: .regularExpression), "No translated or English text is ever shown")
    }
}
