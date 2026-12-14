import XCTest
@MainActor final class DiaryHubUITests: XCTestCase {
    /// Owner, 10 Dec 2026: «الثلاثة معًا» — years → months → days, the line with its year rail, and the photo wall.
    func testYearMonthDayTimelinePhotosAndCalendarPersistence() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": "editor", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        app.launch(); XCTAssertTrue(app.diaryDoor("diary-days").waitForExistence(timeout: 25)); app.diaryDoor("diary-days").tap()
        showDayView("calendar", app)
        XCTAssertTrue(app.buttons["diary-hub-index-year-2026"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["diary-hub-index-year-2026"].isSelected)
        XCTAssertTrue(app.buttons["diary-month-10"].waitForExistence(timeout: 10)); capture(app,"M3-V07-hub-L")
        app.tapDiaryMonth(10)
        let allMonths = app.buttons["diary-calendar-scale-year"]; XCTAssertTrue(allMonths.waitForExistence(timeout: 5), app.debugDescription)
        let day = app.buttons["diary-calendar-day-2026-10-15"]; XCTAssertTrue(day.waitForExistence(timeout: 5)); capture(app,"M3-V07-month-L"); day.tap()
        XCTAssertTrue(app.buttons["diary-day-write"].waitForExistence(timeout: 10)); app.closeDiaryDay()
        allMonths.tap(); XCTAssertTrue(app.buttons["diary-month-10"].waitForExistence(timeout: 5), app.debugDescription)
        showDayView("timeline", app); XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'diary-hub-day-'")).firstMatch.waitForExistence(timeout: 10), "«الخط» lists the past days: \(app.debugDescription)")
        capture(app, "M3-V07-line-L")
        showDayView("photos", app); XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'diary-photo-'")).firstMatch.waitForExistence(timeout: 10), app.debugDescription); capture(app,"M3-V07-photos-L")
        showDayView("calendar", app)
        let hijri = app.buttons["diary-calendar-hijri"]; for _ in 0..<4 where !hijri.isHittable { app.swipeUp() }; hijri.tap()
        XCTAssertTrue(app.staticTexts["diary-hub-year"].waitForExistence(timeout: 10)); XCTAssertEqual(app.staticTexts["diary-hub-year"].label,"١٤٤٨")
        app.terminate(); app.launch(); XCTAssertTrue(app.diaryDoor("diary-days").waitForExistence(timeout: 25)); app.diaryDoor("diary-days").tap()
        showDayView("calendar", app)
        XCTAssertTrue(app.staticTexts["diary-hub-year"].waitForExistence(timeout: 10)); XCTAssertEqual(app.staticTexts["diary-hub-year"].label,"١٤٤٨")
    }

    func testAudioOnlyDayAppearsInYearsAndCalendar() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": "audioOnlyYear",
            "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        app.launch()
        XCTAssertTrue(app.diaryDoor("diary-days").waitForExistence(timeout: 25), app.debugDescription)
        app.diaryDoor("diary-days").tap()
        let year = app.buttons["diary-hub-index-year-2025"]
        XCTAssertTrue(year.waitForExistence(timeout: 10), "An audio-only day must still give its year a place: \(app.debugDescription)")
        year.tap()
        app.tapDiaryMonth(6)
        let audioDay = app.buttons["diary-calendar-day-2025-06-15"]
        XCTAssertTrue(audioDay.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(audioDay.value as? String, "فيه ذكرى محفوظة")
        capture(app, "OWNER-diary-audio-only-calendar-L")
    }

    func testPhotoWallOpensTheChosenPhotoAndReturnsToItsPlace() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": "photos",
            "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        app.launch()
        XCTAssertTrue(app.diaryDoor("diary-days").waitForExistence(timeout: 25), app.debugDescription)
        app.diaryDoor("diary-days").tap()
        showDayView("photos", app)
        let photo = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'diary-photo-'" )).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15), app.debugDescription)
        let photoID = String(photo.identifier.dropFirst("diary-photo-".count))
        let originalFrame = photo.frame
        photo.tap()

        let selectedImage = app.descendants(matching: .any).matching(identifier: "diary-photo-viewer-item-" + photoID).firstMatch
        XCTAssertTrue(selectedImage.waitForExistence(timeout: 15), "The photo wall must open the tapped image: \(app.debugDescription)")
        app.buttons["diary-photo-viewer-close"].tap()
        XCTAssertTrue(app.buttons["diary-day-close"].waitForExistence(timeout: 10), app.debugDescription)
        app.closeDiaryDay()

        let returnedPhoto = app.buttons["diary-photo-" + photoID]
        XCTAssertTrue(returnedPhoto.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(returnedPhoto.isHittable, "The archive should return to the same visible photo")
        XCTAssertEqual(returnedPhoto.frame.minY, originalFrame.minY, accuracy: 3, "The wall should retain its prior scroll position")
    }

    /// Owner trial, 22 Oct 2026. Runs only when TEST_RUNNER_MADAR_TRIAL_ZIP names the converted old-Madar diary; it
    /// imports into a fresh UI-test store through the shipped Day One importer and captures the rooms at real volume.
    func testOwnerLegacyDiaryTrial() throws {
        let env = ProcessInfo.processInfo.environment
        guard let zip = env["MADAR_TRIAL_ZIP"] else { throw XCTSkip("Owner data trial only") }
        let report = zip + ".report.json"; try? FileManager.default.removeItem(atPath: report)
        let app = XCUIApplication(); app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_LEGACY_DIARY_ZIP": zip, "MADAR_UI_LEGACY_REPORT": report,
            "MADAR_UI_TRAVEL_FIX": "24.7136,46.6753,الرياض,SA,Asia/Riyadh", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light"]
        app.launch()
        let deadline = Date().addingTimeInterval(600)
        while !FileManager.default.fileExists(atPath: report) && Date() < deadline { _ = app.wait(for: .runningForeground, timeout: 2); Thread.sleep(forTimeInterval: 2) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: report), "No trial report")
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: report))) as? [String: Any])
        XCTAssertNil(result["error"], "The local trial reported an error; inspect its private report on this Mac")
        let store = try XCTUnwrap(result["store"] as? [String: Int])
        XCTAssertGreaterThan(store["entries"] ?? 0, 0)
        XCTAssertEqual(store["legacyPolicy"], store["entries"], "Every imported entry retains its stored legacy day")
        let exported = try XCTUnwrap(result["export"] as? [String: Any])
        XCTAssertEqual(exported["days"] as? Int, store["days"], "The whole imported diary must be exportable")
        let notes = app.buttons["tab-notes"]; XCTAssertTrue(notes.waitForExistence(timeout: 20), app.debugDescription); notes.tap()
        let next = app.buttons["diary-welcome-next"]
        if next.waitForExistence(timeout: 5) { capture(app, "TRIAL-diary-welcome-L"); for _ in 0..<6 where next.exists { next.tap(); _ = app.diaryDoor("diary-days").waitForExistence(timeout: 2) } }
        XCTAssertTrue(app.diaryDoor("diary-days").waitForExistence(timeout: 20), app.debugDescription); capture(app, "TRIAL-diary-home-L")
        app.swipeUp(velocity: .slow); capture(app, "TRIAL-diary-home-s1-L"); app.swipeDown(velocity: .slow); app.swipeDown(velocity: .slow)
        let opened = Date(); app.diaryDoor("diary-days").tap()
        XCTAssertTrue(app.buttons["diary-hub-view-calendar"].waitForExistence(timeout: 30)); capture(app, "TRIAL-diary-hub-L")
        add(XCTAttachment(string: "hub opened in \(Date().timeIntervalSince(opened)) s"))
        capture(app, "TRIAL-diary-timeline-L")
        showDayView("photos", app); capture(app, "TRIAL-diary-photos-L")
    }
    private func capture(_ app: XCUIApplication,_ name:String) { let shot = XCTAttachment(screenshot:app.screenshot()); shot.name=name; shot.lifetime = .keepAlways; add(shot) }
    /// Owner, 10 Dec 2026: the archive's three views are one segmented row.
    private func showDayView(_ id: String, _ app: XCUIApplication) {
        let option = app.buttons["diary-hub-view-" + id]
        XCTAssertTrue(option.waitForExistence(timeout: 15), app.debugDescription); option.tap()
    }

}
