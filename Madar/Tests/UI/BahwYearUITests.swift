import XCTest

/// M4-V03 · bahw/04-W3-Sana: the year screen opens from the lobby, shows the strips and what matters, and a user day saves and undoes.
@MainActor final class BahwYearUITests: XCTestCase {
    func testYearScreenAndUserDay() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_NOW": "2026-10-09T16:20:00+03:00", "MADAR_UI_THEME": "light"]
        app.launch(); finishOnboarding(app)
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
        XCTAssertTrue(element("bahw-block-year").waitForExistence(timeout: 15), app.debugDescription)
        element("bahw-block-year").tap()
        XCTAssertTrue(element("bahw-year-hero").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(element("bahw-year-hero").label.contains("رمضان بعد ١٢٢"), element("bahw-year-hero").label)
        for id in ["bahw-year-strip", "bahw-strip-month", "bahw-strip-week", "bahw-strip-day"] { XCTAssertTrue(element(id).exists, id) }
        XCTAssertFalse(element("bahw-strip-day").label.contains("·"))
        // v1 ships the strip only: no view switcher.
        XCTAssertFalse(app.buttons["العِقد"].exists)
        capture(app, "M4-V03-year-L")
        app.swipeUp(); XCTAssertTrue(element("bahw-matter-رمضان").waitForExistence(timeout: 5)); capture(app, "M4-V03-year-s1-L")
        app.swipeUp(); capture(app, "M4-V03-year-s2-L"); app.swipeDown()

        let mattersCount = app.staticTexts.containing(NSPredicate(format: "label ENDSWITH %@", "الأقرب أولًا")).firstMatch
        app.buttons["أيامي"].tap()
        XCTAssertTrue(app.staticTexts["لم تضف يومًا بعد. أضف يومًا يهمّك ليظهر هنا."].waitForExistence(timeout: 5))
        XCTAssertFalse(mattersCount.exists)
        app.buttons["المواسم"].tap()
        XCTAssertTrue(mattersCount.waitForExistence(timeout: 5))
        element("bahw-add-day").tap()
        let title = element("bahw-day-title"); XCTAssertTrue(title.waitForExistence(timeout: 5)); title.tap(); title.typeText("هدية أمي")
        app.buttons["bahw-day-save"].tap()
        XCTAssertTrue(element("bahw-matter-هدية أمي").waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["أيامي"].isSelected)
        XCTAssertFalse(element("bahw-matter-رمضان").exists)
        capture(app, "M4-V03-mine-L")
        element("bahw-matter-هدية أمي").tap()
        let delete = app.buttons["bahw-day-delete"]; XCTAssertTrue(delete.waitForExistence(timeout: 5)); delete.tap()
        app.slideToConfirm(fraction: 0.4)
        let cancel = app.buttons["madar-swipe-cancel"]
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        XCTAssertTrue(app.madarSwipeConfirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue(delete.isHittable)
        delete.tap()
        app.slideToConfirm()
        XCTAssertTrue(element("bahw-matter-هدية أمي").waitForNonExistence(timeout: 8))
        element("bahw-year-back").tap()
        XCTAssertTrue(element("bahw-greeting").waitForExistence(timeout: 5))
    }
    func testMonthDetailsShowBothCalendarsAndReturnToTheYear() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "MADAR_UI_STORE_ID": UUID().uuidString,
            "MADAR_UI_HABIT_FIXTURE": "empty",
            "MADAR_UI_FIRST_CALENDAR": "gregorian",
            "MADAR_UI_NOW": "2026-10-25T12:00:00+03:00",
            "MADAR_UI_SIZE": "L",
            "MADAR_UI_THEME": "light"
        ]
        app.launch()
        let block = app.descendants(matching: .any)["bahw-block-year"].firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 25), app.debugDescription)
        for _ in 0..<6 where !block.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(block.isHittable, app.debugDescription)
        block.tap()
        let hero = app.descendants(matching: .any)["bahw-year-hero"].firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 10), app.debugDescription)

        let october = app.buttons["bahw-year-month-10"]
        XCTAssertTrue(october.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(october.isHittable, app.debugDescription)
        october.tap()
        let detail = app.descendants(matching: .any)["bahw-month-detail-title"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 8), app.debugDescription)
        let selectedMonth = app.staticTexts["bahw-month-detail-selected-month"]
        XCTAssertTrue(selectedMonth.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(selectedMonth.label.contains("أكتوبر"), selectedMonth.label)
        let dualRange = app.staticTexts["bahw-month-detail-dual-range"]
        XCTAssertTrue(dualRange.waitForExistence(timeout: 5), app.debugDescription)
        let rangeEnds = dualRange.label.components(separatedBy: " – ")
        XCTAssertEqual(rangeEnds.count, 2, dualRange.label)
        for rangeEnd in rangeEnds {
            XCTAssertTrue(rangeEnd.contains("م") && rangeEnd.contains("هـ"), rangeEnd)
            XCTAssertLessThan(try XCTUnwrap(rangeEnd.range(of: " م")?.lowerBound), try XCTUnwrap(rangeEnd.range(of: " هـ")?.lowerBound), rangeEnd)
        }
        XCTAssertTrue(app.staticTexts["لا أحداث مسجّلة في هذا الشهر."].waitForExistence(timeout: 10), app.debugDescription)
        capture(app, "M4-V03-year-month-detail-L")

        app.buttons["bahw-month-back"].tap()
        XCTAssertTrue(detail.waitForNonExistence(timeout: 5))
        XCTAssertTrue(hero.exists)
        XCTAssertTrue(october.exists)
    }
    func testMonthRemovesDiaryExcerptAfterItsEntryIsDeleted() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "MADAR_UI_STORE_ID": UUID().uuidString,
            "MADAR_UI_DIARY_FIXTURE": "return",
            "MADAR_UI_HABIT_FIXTURE": "empty",
            "MADAR_UI_NOW": "2026-10-25T12:00:00+03:00",
            "MADAR_UI_SIZE": "L",
            "MADAR_UI_THEME": "light"
        ]
        app.launch()
        let lobby = app.buttons["tab-foundation"]
        XCTAssertTrue(lobby.waitForExistence(timeout: 10), app.debugDescription)
        lobby.tap()
        let yearBlock = app.descendants(matching: .any)["bahw-block-year"].firstMatch
        XCTAssertTrue(yearBlock.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<6 where !yearBlock.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(yearBlock.isHittable, app.debugDescription)
        yearBlock.tap()
        XCTAssertTrue(app.descendants(matching: .any)["bahw-year-hero"].waitForExistence(timeout: 10), app.debugDescription)

        let october = app.buttons["bahw-year-month-10"]
        for _ in 0..<6 where !october.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(october.isHittable, app.debugDescription)
        october.tap()
        let memory = app.buttons["bahw-month-item-diary-2026-10-20"]
        XCTAssertTrue(memory.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(memory.label.contains("آخر سطر محفوظ قبل الانقطاع"), memory.label)
        memory.tap()

        let entry = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "diary-entry-")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10), app.debugDescription)
        entry.press(forDuration: 1)
        let delete = app.buttons["diary-line-delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), app.debugDescription)
        delete.tap()
        let closeDiary = app.buttons["diary-day-close"]
        XCTAssertTrue(closeDiary.waitForExistence(timeout: 8), app.debugDescription)
        closeDiary.tap()
        let selectedMonth = app.staticTexts["bahw-month-detail-selected-month"]
        XCTAssertTrue(selectedMonth.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(selectedMonth.label.contains("أكتوبر"), selectedMonth.label)
        XCTAssertTrue(memory.waitForNonExistence(timeout: 10), app.debugDescription)
        app.terminate()
    }
    func testMonthHabitOpensAndReturnsToTheSameMonth() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "MADAR_UI_STORE_ID": UUID().uuidString,
            "MADAR_UI_HABIT_FIXTURE": "showcase",
            "MADAR_UI_NOW": "2026-10-25T12:00:00+03:00",
            "MADAR_UI_SIZE": "L",
            "MADAR_UI_THEME": "light"
        ]
        app.launch()
        let year = app.descendants(matching: .any)["bahw-block-year"].firstMatch
        XCTAssertTrue(year.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<6 where !year.isHittable { app.swipeUp(velocity: .slow) }
        year.tap()

        let october = app.buttons["bahw-year-month-10"]
        for _ in 0..<6 where !october.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(october.isHittable, app.debugDescription)
        october.tap()

        let habit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "bahw-month-item-habit-")).firstMatch
        XCTAssertTrue(habit.waitForExistence(timeout: 10), app.debugDescription)
        let originalIdentifier = habit.identifier
        habit.tap()
        XCTAssertTrue(app.staticTexts["habits-title"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.staticTexts["habit-progress"].waitForExistence(timeout: 8), app.debugDescription)
        app.buttons["تمّ"].tap()

        let selectedMonth = app.staticTexts["bahw-month-detail-selected-month"]
        XCTAssertTrue(selectedMonth.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(selectedMonth.label.contains("أكتوبر"), selectedMonth.label)
        XCTAssertTrue(app.buttons[originalIdentifier].waitForExistence(timeout: 10), app.debugDescription)
    }

    func testMonthIncludesReviewProgressAndReturnsFromItsHistory() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "MADAR_UI_STORE_ID": UUID().uuidString,
            "MADAR_UI_QURAN_FIXTURE": "dayClose",
            "MADAR_UI_HABIT_FIXTURE": "empty",
            "MADAR_UI_FIRST_CALENDAR": "gregorian",
            "MADAR_UI_NOW": "2026-10-25T12:00:00+03:00",
            "MADAR_UI_SIZE": "L",
            "MADAR_UI_THEME": "light"
        ]
        app.launch()
        let lobby = app.buttons["tab-foundation"]
        XCTAssertTrue(lobby.waitForExistence(timeout: 15), app.debugDescription)
        lobby.tap()
        let yearBlock = app.descendants(matching: .any)["bahw-block-year"].firstMatch
        XCTAssertTrue(yearBlock.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<6 where !yearBlock.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(yearBlock.isHittable, app.debugDescription)
        yearBlock.tap()
        XCTAssertTrue(app.descendants(matching: .any)["bahw-year-hero"].waitForExistence(timeout: 10), app.debugDescription)

        let october = app.buttons["bahw-year-month-10"]
        for _ in 0..<6 where !october.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(october.isHittable, app.debugDescription)
        october.tap()

        let review = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "bahw-month-item-quran-", "المراجعة"
        )).firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.staticTexts["جلسات القرآن"].exists, app.debugDescription)
        capture(app, "M4-V03-year-month-quran-review-L")
        review.tap()

        let record = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "quran-history-record-")).firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(record.label.contains("مراجعة"), record.label)
        app.buttons["quran-screen-close"].tap()
        XCTAssertTrue(app.buttons["quran-week-open"].waitForExistence(timeout: 8), app.debugDescription)
        lobby.tap()
        let selectedMonth = app.staticTexts["bahw-month-detail-selected-month"]
        XCTAssertTrue(selectedMonth.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(selectedMonth.label.contains("أكتوبر"), selectedMonth.label)
        XCTAssertTrue(review.waitForExistence(timeout: 8), app.debugDescription)
    }

    func testMonthTripOpensItsTravelDetailsAndReturnsToTheSameMonth() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "MADAR_UI_STORE_ID": UUID().uuidString,
            "MADAR_UI_DIARY_FIXTURE": "travel",
            "MADAR_UI_HABIT_FIXTURE": "empty",
            "MADAR_UI_MONEY_FIXTURE": "empty",
            "MADAR_UI_NOW": "2026-10-25T12:00:00+03:00",
            "MADAR_UI_SIZE": "L",
            "MADAR_UI_THEME": "light"
        ]
        app.launch()
        let trip = openOctoberTripDetails(in: app)
        let diaryActivity = app.staticTexts["bahw-trip-activity-diary"]
        XCTAssertTrue(diaryActivity.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(diaryActivity.label.contains("مدخل واحد"), diaryActivity.label)
        XCTAssertTrue(app.staticTexts["bahw-trip-activity-reading"].exists)
        XCTAssertTrue(app.staticTexts["bahw-trip-activity-habits"].exists)
        XCTAssertTrue(app.staticTexts["bahw-trip-activity-money-time"].exists)
        XCTAssertTrue(app.staticTexts["bahw-trip-activity-money-linked"].exists)
        for _ in 0..<3 where !diaryActivity.isHittable {
            let scroll = app.scrollViews.firstMatch
            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
                .press(forDuration: 0.1, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28)))
        }
        XCTAssertTrue(diaryActivity.isHittable, app.debugDescription)
        let activityShot = XCTAttachment(screenshot: app.screenshot())
        activityShot.name = "OR-19-trip-activity-summary-L"
        activityShot.lifetime = .keepAlways
        add(activityShot)
        capture(app, "BAHW-month-trip-detail-L")

        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.52))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.94))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(app.staticTexts["bahw-month-detail-selected-month"].waitForExistence(timeout: 10), app.debugDescription)

        let selectedMonth = app.staticTexts["bahw-month-detail-selected-month"]
        XCTAssertTrue(selectedMonth.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(selectedMonth.label.contains("أكتوبر"), selectedMonth.label)
        XCTAssertTrue(trip.waitForExistence(timeout: 8), app.debugDescription)
        app.terminate()
    }

    func testTripActivitySummaryHidesMoneyWhenMoneyIsHidden() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "MADAR_UI_STORE_ID": UUID().uuidString,
            "MADAR_UI_DIARY_FIXTURE": "travel",
            "MADAR_UI_HABIT_FIXTURE": "empty",
            "MADAR_UI_MONEY_FIXTURE": "hidden",
            "MADAR_UI_NOW": "2026-10-25T12:00:00+03:00",
            "MADAR_UI_SIZE": "L",
            "MADAR_UI_THEME": "light"
        ]
        app.launch()
        _ = openOctoberTripDetails(in: app)
        let diaryActivity = app.staticTexts["bahw-trip-activity-diary"]
        XCTAssertTrue(diaryActivity.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.staticTexts["bahw-trip-activity-money-time"].exists, app.debugDescription)
        XCTAssertFalse(app.staticTexts["bahw-trip-activity-money-linked"].exists, app.debugDescription)
        let hiddenShot = XCTAttachment(screenshot: app.screenshot())
        hiddenShot.name = "OR-19-trip-activity-money-hidden-L"
        hiddenShot.lifetime = .keepAlways
        add(hiddenShot)
        app.terminate()
    }

    func testMonthTripAcrossBoundaryAppearsInBothMonths() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "MADAR_UI_STORE_ID": UUID().uuidString,
            "MADAR_UI_DIARY_FIXTURE": "travelMonthBoundary",
            "MADAR_UI_HABIT_FIXTURE": "empty",
            "MADAR_UI_FIRST_CALENDAR": "gregorian",
            "MADAR_UI_NOW": "2026-10-25T12:00:00+03:00",
            "MADAR_UI_SIZE": "L",
            "MADAR_UI_THEME": "light"
        ]
        app.launch()
        let lobby = app.buttons["tab-foundation"]
        XCTAssertTrue(lobby.waitForExistence(timeout: 12), app.debugDescription)
        lobby.tap()
        let year = app.descendants(matching: .any)["bahw-block-year"].firstMatch
        XCTAssertTrue(year.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<6 where !year.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(year.isHittable, app.debugDescription)
        year.tap()

        let arrivalMonth = app.buttons["bahw-year-month-9"]
        XCTAssertTrue(arrivalMonth.waitForExistence(timeout: 8), app.debugDescription)
        for _ in 0..<6 where !arrivalMonth.isHittable { app.swipeDown(velocity: .slow) }
        if arrivalMonth.isHittable {
            arrivalMonth.tap()
        } else {
            XCTAssertTrue(app.frame.contains(CGPoint(x: arrivalMonth.frame.midX, y: arrivalMonth.frame.midY)), app.debugDescription)
            arrivalMonth.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        let arrival = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "bahw-month-item-trip-arrival-", "إسطنبول"
        )).firstMatch
        XCTAssertTrue(arrival.waitForExistence(timeout: 12), app.debugDescription)
        app.buttons["bahw-month-back"].tap()

        let returnMonth = app.buttons["bahw-year-month-10"]
        XCTAssertTrue(returnMonth.waitForExistence(timeout: 8), app.debugDescription)
        for _ in 0..<6 where !returnMonth.isHittable { app.swipeDown(velocity: .slow) }
        if returnMonth.isHittable {
            returnMonth.tap()
        } else {
            XCTAssertTrue(app.frame.contains(CGPoint(x: returnMonth.frame.midX, y: returnMonth.frame.midY)), app.debugDescription)
            returnMonth.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        let returned = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "bahw-month-item-trip-return-", "إسطنبول"
        )).firstMatch
        XCTAssertTrue(returned.waitForExistence(timeout: 12), app.debugDescription)
    }

    func testMonthHabitCountsNetDaysAfterUndo() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "MADAR_UI_STORE_ID": UUID().uuidString,
            "MADAR_UI_HABIT_FIXTURE": "monthUndo",
            "MADAR_UI_FIRST_CALENDAR": "gregorian",
            "MADAR_UI_NOW": "2026-10-25T12:00:00+03:00",
            "MADAR_UI_SIZE": "L",
            "MADAR_UI_THEME": "light"
        ]
        app.launch()
        let year = app.descendants(matching: .any)["bahw-block-year"].firstMatch
        XCTAssertTrue(year.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<6 where !year.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(year.isHittable, app.debugDescription)
        year.tap()
        let october = app.buttons["bahw-year-month-10"]
        XCTAssertTrue(october.waitForExistence(timeout: 8), app.debugDescription)
        for _ in 0..<6 where !october.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(october.isHittable, app.debugDescription)
        october.tap()
        let habit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "bahw-month-item-habit-")).firstMatch
        XCTAssertTrue(habit.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(habit.label.contains("عادة ذات تراجع محفوظ"), habit.label)
        XCTAssertTrue(habit.label.contains("يوم واحد"), "The undone day must not remain in the active-day count. \(habit.label)")
    }

    func testMonthFinishedBookOpensAndReturnsToItsMonth() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "MADAR_UI_STORE_ID": UUID().uuidString,
            "MADAR_UI_MIHBARA_FIXTURE": "home",
            "MADAR_UI_MIHBARA_YEAR_FINISHED_BOOK": "1",
            "MADAR_UI_FIRST_CALENDAR": "gregorian",
            "MADAR_UI_NOW": "2026-10-25T12:00:00+03:00",
            "MADAR_UI_SIZE": "L",
            "MADAR_UI_THEME": "light"
        ]
        app.launch()
        let year = app.descendants(matching: .any)["bahw-block-year"].firstMatch
        XCTAssertTrue(year.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<6 where !year.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(year.isHittable, app.debugDescription)
        year.tap()
        let october = app.buttons["bahw-year-month-10"]
        XCTAssertTrue(october.waitForExistence(timeout: 8), app.debugDescription)
        for _ in 0..<6 where !october.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(october.isHittable, app.debugDescription)
        october.tap()

        let book = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "bahw-month-item-book-", "كتاب أنهيته هذا الشهر"
        )).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 12), app.debugDescription)
        book.tap()
        let reRead = app.buttons["mihbara-paper-start"]
        XCTAssertTrue(reRead.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(reRead.label, "أعد قراءته", app.debugDescription)
        let dragStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
        dragStart.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.96)))
        XCTAssertTrue(reRead.waitForNonExistence(timeout: 8), app.debugDescription)
        let lobby = app.buttons["tab-foundation"]
        XCTAssertTrue(lobby.waitForExistence(timeout: 8), app.debugDescription)
        lobby.tap()
        let selectedMonth = app.staticTexts["bahw-month-detail-selected-month"]
        XCTAssertTrue(selectedMonth.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(selectedMonth.label.contains("أكتوبر"), selectedMonth.label)
        XCTAssertTrue(book.waitForExistence(timeout: 10), app.debugDescription)
    }

    func testMonthPersonalDayOpensAndSavesAnEdit() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "MADAR_UI_STORE_ID": UUID().uuidString,
            "MADAR_UI_HABIT_FIXTURE": "empty",
            "MADAR_UI_FIRST_CALENDAR": "gregorian",
            "MADAR_UI_NOW": "2026-10-25T12:00:00+03:00",
            "MADAR_UI_SIZE": "L",
            "MADAR_UI_THEME": "light"
        ]
        app.launch()
        let block = app.descendants(matching: .any)["bahw-block-year"].firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 25), app.debugDescription)
        for _ in 0..<6 where !block.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(block.isHittable, app.debugDescription)
        block.tap()
        XCTAssertTrue(app.descendants(matching: .any)["bahw-year-hero"].waitForExistence(timeout: 10), app.debugDescription)

        let add = app.buttons["bahw-add-day"]
        for _ in 0..<6 where !add.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(add.isHittable, app.debugDescription)
        add.tap()
        let title = app.textFields["bahw-day-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        title.tap(); title.typeText("ذكرى للتحرير\n")
        let createSave = app.buttons["bahw-day-save"]
        for _ in 0..<6 where !createSave.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(createSave.isHittable, app.debugDescription)
        createSave.tap()
        XCTAssertTrue(createSave.waitForNonExistence(timeout: 10), app.debugDescription)

        let october = app.buttons["bahw-year-month-10"]
        for _ in 0..<8 where !october.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(october.isHittable, app.debugDescription)
        october.tap()
        let item = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "bahw-month-item-personal-")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(item.label.contains("ذكرى للتحرير"), item.label)
        XCTAssertTrue(item.label.contains("هـ") && item.label.contains("م"), item.label)
        item.tap()

        let editTitle = app.textFields["bahw-day-title"]
        XCTAssertTrue(editTitle.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(editTitle.value as? String, "ذكرى للتحرير")
        editTitle.tap(); editTitle.typeText(" بعد التعديل")
        let save = app.buttons["bahw-day-save"]
        for _ in 0..<6 where !save.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(save.isHittable, app.debugDescription)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(item.label.contains("ذكرى للتحرير بعد التعديل"), item.label)
    }
    func testSelectedYearStillShowsItsOtherCalendar() throws {
        continueAfterFailure = false
        for firstCalendar in ["gregorian", "hijri"] {
            for (mode, attachment) in [("hijri", "M4-V03-year-hijri-paired-L"), ("gregorian", "M4-V03-year-gregorian-paired-L")] {
            let app = XCUIApplication()
            app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_HABIT_FIXTURE": "empty", "MADAR_UI_SIZE": "L",
                "MADAR_UI_FIRST_CALENDAR": firstCalendar, "MADAR_UI_NOW": "2026-10-09T16:20:00+03:00",
                "MADAR_UI_THEME": "light", "MADAR_UI_UNDO_SECONDS": "2"]
            app.launch(); finishOnboarding(app)
            // The lobby's own «خصّص مدار» door: the path a person takes.
            let customize = app.buttons["bahw-customize"]
            XCTAssertTrue(customize.waitForExistence(timeout: 10), app.debugDescription)
            customize.tap()
            let search = app.textFields["settings-search"]
            XCTAssertTrue(search.waitForExistence(timeout: 10), app.debugDescription)
            search.tap(); search.typeText("أي سنة")
            let option = app.buttons["option-bahw.yearWhich-\(mode)"]
            XCTAssertTrue(option.waitForExistence(timeout: 8), app.debugDescription)
            option.tap()
            // Choosing the room tab dismisses the keyboard. Its Search key may still
            // appear in accessibility after it has moved below the screen.
            let lobby = app.buttons["tab-foundation"]
            XCTAssertTrue(lobby.waitForExistence(timeout: 8), app.debugDescription)
            lobby.tap()
            let yearBlock = app.descendants(matching: .any)["bahw-block-year"]
            XCTAssertTrue(yearBlock.waitForExistence(timeout: 10), app.debugDescription)
            for _ in 0..<5 where !yearBlock.isHittable { app.swipeUp(velocity: .slow) }
            yearBlock.tap()
            let hero = app.descendants(matching: .any)["bahw-year-hero"]
            XCTAssertTrue(hero.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertTrue(hero.label.contains("هـ") && hero.label.contains("م"), hero.label)
            let strip = app.descendants(matching: .any)["bahw-year-strip"]
            let stripDates = strip.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: "، ")
            XCTAssertTrue(stripDates.contains("هـ") && stripDates.contains("م"), "The year strip should keep both calendars visible: \(stripDates)")
            XCTAssertTrue(app.buttons["undo-button"].waitForNonExistence(timeout: 12), "Wait for the settings receipt before capturing the year screen.")
            if firstCalendar == "gregorian" { capture(app, attachment) }
            app.buttons["bahw-year-month-1"].tap()
            let month = app.staticTexts["bahw-month-detail-selected-month"]
            XCTAssertTrue(month.waitForExistence(timeout: 8), app.debugDescription)
            XCTAssertTrue(month.label.contains(mode == "hijri" ? "محرم" : "يناير"), month.label)
            let range = app.staticTexts["bahw-month-detail-dual-range"]
            XCTAssertTrue(range.waitForExistence(timeout: 5), app.debugDescription)
            let rangeEnds = range.label.components(separatedBy: " – ")
            XCTAssertEqual(rangeEnds.count, 2, range.label)
            for rangeEnd in rangeEnds {
                XCTAssertTrue(rangeEnd.contains("هـ") && rangeEnd.contains("م"), rangeEnd)
                let gregorianMarker = try XCTUnwrap(rangeEnd.range(of: " م", options: .backwards)?.lowerBound, rangeEnd)
                let hijriMarker = try XCTUnwrap(rangeEnd.range(of: " هـ")?.lowerBound, rangeEnd)
                if firstCalendar == "gregorian" {
                    XCTAssertLessThan(gregorianMarker, hijriMarker, "core.firstCalendar controls each date range end: \(rangeEnd)")
                } else {
                    XCTAssertLessThan(hijriMarker, gregorianMarker, "core.firstCalendar controls each date range end: \(rangeEnd)")
                }
            }
            if firstCalendar == "gregorian" && mode == "hijri" { capture(app, "M4-V03-month-detail-primary-gregorian-L") }
            app.terminate()
            }
        }
    }
    func testOneTimeDayBeyondTwoYearsHasPreviewSavesAndRelaunches() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_HABIT_FIXTURE": "empty",
            "MADAR_UI_NOW": "2026-10-25T12:00:00+03:00", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_UNDO_SECONDS": "6"]
        func open() {
            let block = app.descendants(matching: .any)["bahw-block-year"]
            XCTAssertTrue(block.waitForExistence(timeout: 25))
            for _ in 0..<6 where !block.isHittable { app.swipeUp(velocity: .slow) }
            block.tap(); XCTAssertTrue(app.descendants(matching: .any)["bahw-year-hero"].waitForExistence(timeout: 10))
        }
        app.launch(); open()
        app.buttons["bahw-add-day"].tap()
        let title = app.textFields["bahw-day-title"]; XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap(); title.typeText("موعد بعيد\n")
        app.segmentedControls["bahw-day-repeats"].buttons["مرة واحدة"].tap()
        let increment = app.buttons["bahw-day-year-Increment"]
        XCTAssertTrue(increment.waitForExistence(timeout: 5))
        for _ in 0..<4 { increment.tap() }
        let repeats = app.segmentedControls["bahw-day-repeats"]
        repeats.buttons["كل سنة"].tap()
        repeats.buttons["مرة واحدة"].tap()
        let preview = app.staticTexts.matching(identifier: "bahw-day-date-preview")
        XCTAssertTrue(preview.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(preview.allElementsBoundByIndex.contains { $0.label.contains("٢٠٣٠") })
        capture(app, "M4-V03-far-future-preview-L")
        app.buttons["bahw-day-save"].tap(); app.buttons["أيامي"].tap()
        let saved = app.descendants(matching: .any).matching(identifier: "bahw-matter-موعد بعيد").firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        _ = app.buttons["تراجع"].waitForNonExistence(timeout: 8)
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(saved.isHittable)
        capture(app, "M4-V03-far-future-saved-L")
        app.terminate(); app.launch(); open(); app.buttons["أيامي"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "bahw-matter-موعد بعيد").firstMatch.waitForExistence(timeout: 10))
    }
    func testConvertingYearlyDayToOneTimeKeepsItsNextOccurrence() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_HABIT_FIXTURE": "empty",
            "MADAR_UI_NOW": "2026-10-25T12:00:00+03:00", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light"]
        app.launch()
        let year = app.descendants(matching: .any)["bahw-block-year"].firstMatch
        XCTAssertTrue(year.waitForExistence(timeout: 25))
        for _ in 0..<6 where !year.isHittable { app.swipeUp(velocity: .slow) }
        year.tap()
        let add = app.buttons["bahw-add-day"]
        for _ in 0..<6 where !add.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(add.isHittable, app.debugDescription)
        add.tap()

        let title = app.textFields["bahw-day-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap(); title.typeText("موعد دوري\n")
        let month = app.buttons["bahw-day-month"].firstMatch
        for _ in 0..<5 where !month.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(month.isHittable, app.debugDescription)
        month.tap()
        let may = app.buttons["مايو"].firstMatch
        XCTAssertTrue(may.waitForExistence(timeout: 5), app.debugDescription)
        may.tap()

        let save = app.buttons["bahw-day-save"]
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        app.buttons["أيامي"].tap()
        let saved = app.descendants(matching: .any).matching(identifier: "bahw-matter-موعد دوري").firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 10), app.debugDescription)
        for _ in 0..<5 where !saved.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(saved.isHittable, app.debugDescription)
        saved.tap()

        let once = app.segmentedControls["bahw-day-repeats"].buttons["مرة واحدة"]
        XCTAssertTrue(once.waitForExistence(timeout: 5))
        once.tap()
        let date = NSPredicate(format: "label CONTAINS %@", "٢٥ مايو ٢٠٢٧")
        let preview = app.staticTexts.matching(identifier: "bahw-day-date-preview").matching(date).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5), app.debugDescription)
        for _ in 0..<5 where !save.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(save.isHittable, app.debugDescription)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        XCTAssertTrue(saved.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(date.evaluate(with: saved), saved.label)
    }

    func testSavedDaysCanBeReadAgainAndDirtyEditorAsksBeforeClosing() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_HABIT_FIXTURE": "empty",
            "MADAR_UI_NOW": "2026-10-25T12:00:00+03:00", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light"]
        let add = app.buttons["bahw-add-day"]
        func openYear() {
            let block = app.descendants(matching: .any)["bahw-block-year"].firstMatch
            XCTAssertTrue(block.waitForExistence(timeout: 25))
            for _ in 0..<6 where !block.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(block.isHittable)
            block.tap()
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            for _ in 0..<6 where !add.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(add.isHittable, app.debugDescription)
        }
        app.launch()
        openYear()
        add.tap()
        let title = app.textFields["bahw-day-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        title.typeText("موعد محفوظ\n")
        let save = app.buttons["bahw-day-save"]
        for _ in 0..<6 where !save.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(save.isHittable)
        save.tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
        app.terminate()

        app.launchEnvironment["MADAR_UI_YEAR_DAYS_READ_FAILURE_ONCE"] = "1"
        app.launch()
        openYear()
        app.buttons["أيامي"].tap()
        let retry = app.buttons["bahw-days-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.staticTexts["لم تضف يومًا بعد. أضف يومًا يهمّك ليظهر هنا."].exists)
        let recoveryShot = XCTAttachment(screenshot: app.screenshot())
        recoveryShot.name = "bahw-year-days-read-retry"
        recoveryShot.lifetime = .keepAlways
        self.add(recoveryShot)
        retry.tap()
        XCTAssertTrue(retry.waitForNonExistence(timeout: 5))
        let saved = app.buttons["bahw-matter-موعد محفوظ"]
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        for _ in 0..<5 where !saved.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(saved.isHittable)
        saved.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        title.typeText(" للتعديل\n")
        let cancel = app.buttons["bahw-day-cancel"]
        cancel.tap()
        let keep = app.alerts.buttons["أكمل التعديل"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        keep.tap()
        XCTAssertEqual(title.value as? String, "موعد محفوظ للتعديل")
        cancel.tap()
        app.alerts.buttons["تجاهل التعديل"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 8))
        XCTAssertTrue(saved.exists)
    }
    /// Owner, 25 Oct: a passed one-time day with «واصل العدّ بعد الموعد» stays and shows the days since it.
    func testPassedOneTimeDayKeepsCountingWhenAsked() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_HABIT_FIXTURE": "empty",
            "MADAR_UI_NOW": "2026-10-25T12:00:00+03:00", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_UNDO_SECONDS": "6"]
        app.launch()
        let block = app.descendants(matching: .any)["bahw-block-year"]
        XCTAssertTrue(block.waitForExistence(timeout: 25))
        for _ in 0..<6 where !block.isHittable { app.swipeUp(velocity: .slow) }
        block.tap(); XCTAssertTrue(app.descendants(matching: .any)["bahw-year-hero"].waitForExistence(timeout: 10))
        app.buttons["bahw-add-day"].tap()
        let title = app.textFields["bahw-day-title"]; XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap(); title.typeText("أول يوم\n")
        app.segmentedControls["bahw-day-repeats"].buttons["مرة واحدة"].tap()
        let decrement = app.buttons["bahw-day-year-Decrement"]; XCTAssertTrue(decrement.waitForExistence(timeout: 5)); decrement.tap()
        let toggle = app.switches["bahw-day-count-up"]; XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        // Without the option a passed one-time day has no occurrence to preview; with it, the day itself shows.
        XCTAssertFalse(app.staticTexts.matching(identifier: "bahw-day-date-preview").firstMatch.exists)
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertTrue(app.staticTexts.matching(identifier: "bahw-day-date-preview").firstMatch.waitForExistence(timeout: 5))
        capture(app, "M4-V03-count-up-editor-L")
        app.buttons["bahw-day-save"].tap(); app.buttons["أيامي"].tap()
        let saved = app.descendants(matching: .any).matching(identifier: "bahw-matter-أول يوم").firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        // 25 Oct 2025 to 25 Oct 2026 is 365 whole days.
        XCTAssertTrue(saved.label.contains("٣٦٥") && saved.label.contains("مضى"), saved.label)
        _ = app.buttons["تراجع"].waitForNonExistence(timeout: 8)
        capture(app, "M4-V03-count-up-saved-L")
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
        let later = app.buttons["first-run-continue"]
        // B2-12: first run now ends after the city, so the second «متابعة» may not exist.
        if later.waitForExistence(timeout: 3) { later.tap(); XCTAssertTrue(later.waitForNonExistence(timeout: 5), app.debugDescription) }
    }
    private func capture(_ app: XCUIApplication, _ name: String) { guard ProcessInfo.processInfo.environment["MADAR_SHOT_DIR"] != nil else { return }; let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }

    private func openOctoberTripDetails(in app: XCUIApplication) -> XCUIElement {
        let lobby = app.buttons["tab-foundation"]
        XCTAssertTrue(lobby.waitForExistence(timeout: 10), app.debugDescription)
        lobby.tap()
        let yearBlock = app.descendants(matching: .any)["bahw-block-year"].firstMatch
        XCTAssertTrue(yearBlock.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<6 where !yearBlock.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(yearBlock.isHittable, app.debugDescription)
        yearBlock.tap()
        let hero = app.descendants(matching: .any)["bahw-year-hero"].firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 10), app.debugDescription)

        let october = app.buttons["bahw-year-month-10"]
        for _ in 0..<6 where !october.isHittable { app.swipeDown(velocity: .slow) }
        if october.isHittable {
            october.tap()
        } else {
            october.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(app.staticTexts["bahw-month-detail-selected-month"].waitForExistence(timeout: 10), app.debugDescription)
        let trip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "bahw-month-item-trip-arrival-")).firstMatch
        XCTAssertTrue(trip.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(trip.label.contains("إسطنبول"), trip.label)
        trip.tap()
        XCTAssertTrue(app.buttons["bahw-trip-end"].waitForExistence(timeout: 10), app.debugDescription)
        let title = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "رحلتك إلى")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(title.label.contains("إسطنبول"), title.label)
        XCTAssertTrue(app.staticTexts["bahw-trip-map-title"].waitForExistence(timeout: 10), app.debugDescription)
        return trip
    }
}

extension XCUIApplication {
    /// The swipe-to-confirm sheet (owner, 23 Nov): drag its knob across the track.
    var madarSwipeConfirm: XCUIElement { descendants(matching: .any)["madar-swipe-confirm"].firstMatch }
    func slideToConfirm(fraction: CGFloat = 1, file: StaticString = #filePath, line: UInt = #line) {
        let track = madarSwipeConfirm
        XCTAssertTrue(track.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        let center = track.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -29, dy: 0))
        let destination = center.withOffset(CGVector(dx: -fraction * (track.frame.width - 40), dy: 0))
        center.press(forDuration: 0.1, thenDragTo: destination)
    }
}
