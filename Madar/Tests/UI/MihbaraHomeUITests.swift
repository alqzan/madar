import XCTest
import UIKit

@MainActor final class MihbaraHomeUITests: XCTestCase {
    // FB-34 (owner): the desk, private notebook and Sunnah wird tests were deleted on 23 Nov 2026; those features left the Mihbara.
    func testReadingStandShowsChapterAndPaceBasedSuggestion() throws {
        continueAfterFailure = false
        let app = app("home")
        app.launchEnvironment["MADAR_UI_MIHBARA_READING_DAYS"] = "1"
        app.launch()
        open(app)

        let recommendation = app.descendants(matching: .any)["mihbara-read-recommendation"]
        for _ in 0..<6 where !(recommendation.exists && recommendation.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(recommendation.waitForExistence(timeout: 8), app.debugDescription)
        let beginSuggestion = app.buttons["mihbara-read-suggestion"]
        XCTAssertTrue(beginSuggestion.waitForExistence(timeout: 5), app.debugDescription)
        let estimate = app.staticTexts["mihbara-read-sessions-estimate"]
        XCTAssertTrue(estimate.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(estimate.label.contains("٣٥"), app.debugDescription)
        shot(app, "M15-reading-suggestion-L")
        let timeChoice = app.buttons["mihbara-read-time"]
        XCTAssertTrue(timeChoice.waitForExistence(timeout: 5), app.debugDescription)
        timeChoice.tap()
        let twentyMinutes = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "٢٠")).firstMatch
        XCTAssertTrue(twentyMinutes.waitForExistence(timeout: 5), app.debugDescription)
        twentyMinutes.tap()
        XCTAssertTrue(estimate.label.contains("١٥"), estimate.label)

        let context = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-reading-context-")).firstMatch
        for _ in 0..<3 where !context.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(context.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(context.isHittable, app.debugDescription)
        context.tap()
        let chapter = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "mihbara-reading-last-chapter-", "الفصل 7")).firstMatch
        XCTAssertTrue(chapter.waitForExistence(timeout: 5), app.debugDescription)
        let lastReading = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-last-reading-date-")).firstMatch
        XCTAssertTrue(lastReading.exists, app.debugDescription)
        shot(app, "M15-reading-context-L")
        reach(app, chapter)
        chapter.tap()
        XCTAssertTrue(app.staticTexts["رحلة القراءة"].waitForExistence(timeout: 5), app.debugDescription)
        let savedPage = app.textFields["mihbara-paper-quick-page"]
        XCTAssertTrue(savedPage.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(savedPage.value as? String, "١٤٧", "Opening the last chapter context must preserve the current paper book and its saved page.\n" + app.debugDescription)
        XCTAssertTrue(app.staticTexts["mihbara-paper-position-summary"].label.contains("١٤٧"), app.debugDescription)
        app.terminate()
    }

    func testBenefitInReadingContextReopensItsSavedPassage() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL))
        app.launchEnvironment["MADAR_UI_MIHBARA_QUOTE_SEARCH"] = "1"
        app.launch()
        open(app)

        let context = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-reading-context-")).firstMatch
        XCTAssertTrue(context.waitForExistence(timeout: 8), app.debugDescription)
        let mainScroll = app.scrollViews.firstMatch
        for _ in 0..<8 where !context.isHittable { mainScroll.swipeUp() }
        XCTAssertTrue(context.isOnScreen(in: app), app.debugDescription)
        context.tapCentre()
        let benefit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-reading-keep-")).firstMatch
        XCTAssertTrue(benefit.waitForExistence(timeout: 8), app.debugDescription)
        for _ in 0..<4 where !benefit.isOnScreen(in: app) { mainScroll.swipeUp() }
        XCTAssertTrue(benefit.isOnScreen(in: app), app.debugDescription)
        benefit.tapCentre()

        let progress = app.progressIndicators["mihbara-reader-progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(String(describing: progress.value).contains("٥٥"), "The benefit from the reading context must reopen its saved EPUB location.\n" + app.debugDescription)
        app.terminate()
    }

    func testQuoteSearchResultOpensReaderAtTheSavedPage() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL))
        app.launchEnvironment["MADAR_UI_MIHBARA_QUOTE_SEARCH"] = "1"
        app.launch()
        open(app)

        let library = app.buttons["mihbara-library"]
        XCTAssertTrue(library.waitForExistence(timeout: 8), app.debugDescription)
        library.tap()
        let search = app.textFields["mihbara-library-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 8), app.debugDescription)
        search.tap()
        search.typeText("نافذة")
        let savedPassage = app.buttons["mihbara-quote-hit"].firstMatch
        XCTAssertTrue(savedPassage.waitForExistence(timeout: 10), app.debugDescription)
        savedPassage.tap()

        let title = app.staticTexts["mihbara-reader-subtitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 15), app.debugDescription)
        let progress = app.progressIndicators["mihbara-reader-progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(String(describing: progress.value).contains("٥٥"), "The kept passage opens at its saved EPUB location, not the book's beginning.\n" + app.debugDescription)
        app.terminate()
    }

    func testPaperPageCanBeCorrectedFromItsBookCardWithoutSavingTheSamePageAgain() throws {
        continueAfterFailure = false
        let app = app("home")
        app.launch()
        open(app)

        let continueButton = app.buttons["mihbara-book-continue"]
        func reachContinueButton() {
            for _ in 0..<14 where !continueButton.isOnScreen(in: app) || continueButton.frame.maxY >= app.frame.maxY - 120 {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.82))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.32)))
            }
            XCTAssertTrue(continueButton.isOnScreen(in: app), app.debugDescription)
            XCTAssertLessThan(continueButton.frame.maxY, app.frame.maxY - 120, app.debugDescription)
        }
        reachContinueButton()
        continueButton.tapCentre()
        let page = app.textFields["mihbara-paper-quick-page"]
        XCTAssertTrue(page.waitForExistence(timeout: 8), app.debugDescription)
        page.tap()
        page.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
        page.typeText("١٤٩")
        if app.toolbars.buttons["تمّ"].exists { app.toolbars.buttons["تمّ"].tap() }
        let save = app.buttons["mihbara-paper-quick-page-save"]
        XCTAssertTrue(save.isEnabled, app.debugDescription)
        save.tap()
        XCTAssertTrue(page.waitForNonExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "صفحة ١٤٩ من ٢٥٠")).firstMatch.waitForExistence(timeout: 8), app.debugDescription)

        reachContinueButton()
        continueButton.tapCentre()
        XCTAssertTrue(page.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(page.value as? String, "١٤٩", app.debugDescription)
        XCTAssertFalse(app.buttons["mihbara-paper-quick-page-save"].isEnabled, "Saving an unchanged position must not create another write.")
        page.tap()
        page.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
        page.typeText("١٤٨")
        if app.toolbars.buttons["تمّ"].exists { app.toolbars.buttons["تمّ"].tap() }
        XCTAssertTrue(app.buttons["mihbara-paper-quick-page-save"].isEnabled, app.debugDescription)
        app.buttons["mihbara-paper-quick-page-save"].tap()
        XCTAssertTrue(page.waitForNonExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "صفحة ١٤٨ من ٢٥٠")).firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        let undo = app.buttons["undo-button"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "A corrected page position should expose its undo action.")
        undo.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "صفحة ١٤٩ من ٢٥٠")).firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        reachContinueButton(); continueButton.tapCentre()
        XCTAssertTrue(page.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(page.value as? String, "١٤٩", app.debugDescription)
        app.terminate()
    }

    /// Owner, 30 Oct: the daily reading goal is the «القراءة» habit, read from the Mihbara's own sessions.
    func testReadingGoalCreatesTheLinkedHabitAndShowsTheWeek() throws {
        continueAfterFailure = false
        let app = app("home")
        app.launchEnvironment["MADAR_UI_MIHBARA_READING_DAYS"] = "1"
        app.launch()
        open(app)
        let card = app.descendants(matching: .any)["mihbara-reading-goal"]
        for _ in 0..<6 where !app.buttons["mihbara-goal-create"].isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(app.buttons["mihbara-goal-create"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(card.staticTexts["تقرأ غالبًا بعد العشاء"].exists, app.debugDescription)
        shot(app, "MIH-GOAL-before-L")
        app.buttons["mihbara-goal-column-2026-10-14"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-goal-day"].waitForExistence(timeout: 4), app.debugDescription)
        shot(app, "MIH-GOAL-day-L")
        app.buttons["mihbara-goal-create"].tap()
        let save = app.buttons["habit-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["habit-reading-unit"].exists, app.debugDescription)
        shot(app, "MIH-GOAL-editor-L")
        // The target typed for minutes survives a look at pages and back (it used to reset to 15).
        let unit = app.descendants(matching: .any)["habit-reading-unit"]
        let target = app.descendants(matching: .any)["habit-target"]
        XCTAssertTrue(target.waitForExistence(timeout: 4), app.debugDescription)
        target.buttons.element(boundBy: 1).tap()   // «+» once: 15 → 20 minutes (FB-39: minutes step by 5)
        unit.buttons["بالصفحات"].tap()
        unit.buttons["بالدقائق"].tap()
        XCTAssertTrue(target.label.contains("٢٠"), target.label)
        save.tap()
        let left = app.staticTexts["mihbara-goal-left"]
        XCTAssertTrue(left.waitForExistence(timeout: 10), app.debugDescription)
        // 8 minutes read that day against the 20-minute target kept above: 12 left (it was 7 left of the default 15).
        XCTAssertEqual(left.label, "بقي ١٢ دقيقة")
        for _ in 0..<3 where !app.buttons["mihbara-goal-edit"].isHittable { app.swipeUp(velocity: .slow) }
        shot(app, "MIH-GOAL-after-L")
        app.terminate()
    }

    /// Owner, 30 Oct: «سلة المحذوفات» brings a deleted book back after the undo toast is gone.
    /// Owner, 30 Oct: the goal can be minutes, pages or chapters, says what it costs in the other unit from the reader's own pace,
    /// predicts when the book ends, and can be read past. Values worked by hand from the fixture's six sessions (104 minutes, 40 pages):
    /// 156 s a page; 10 pages = 26 minutes; 7 pages left = 18.2, so 19 minutes; 40 pages / 14 days, 103 pages left = 36.05, so 37 days.
    func testFlexibleReadingGoalIsSmartAndCanBeExceeded() throws {
        continueAfterFailure = false
        let app = app("home")
        app.launchEnvironment["MADAR_UI_MIHBARA_READING_DAYS"] = "1"
        app.launch()
        open(app)
        for _ in 0..<6 where !app.buttons["mihbara-goal-create"].isHittable { app.swipeUp(velocity: .slow) }
        let finish = app.descendants(matching: .any).matching(identifier: "mihbara-goal-finish").firstMatch
        XCTAssertTrue(finish.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(finish.label.contains("٣٧"), finish.label)
        app.buttons["mihbara-goal-create"].tap()
        let save = app.buttons["habit-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 8), app.debugDescription)
        let unit = app.descendants(matching: .any)["habit-reading-unit"]
        unit.buttons["بالصفحات"].tap()
        let hint = app.descendants(matching: .any).matching(identifier: "habit-reading-hint").firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(hint.label.contains("٢٦"), hint.label)
        shot(app, "MIH-GOAL-pages-hint-L")
        unit.buttons["بالفصول"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "habit-reading-hint").firstMatch.label.contains("دقيقة"), app.debugDescription)
        unit.buttons["بالصفحات"].tap()
        save.tap()
        let left = app.staticTexts["mihbara-goal-left"]
        XCTAssertTrue(left.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(left.label, "بقي ٧ صفحات")
        let estimate = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "بحسب وتيرتك")).firstMatch
        XCTAssertTrue(estimate.waitForExistence(timeout: 4), "no estimate line")
        XCTAssertTrue(estimate.label.contains("١٩"), "estimate says: " + estimate.label)
        for _ in 0..<3 where !app.buttons["mihbara-goal-edit"].isHittable { app.swipeUp(velocity: .slow) }
        shot(app, "MIH-GOAL-pages-L")
        // The unit of a goal already made can change, and reading past a small goal is said.
        app.buttons["mihbara-goal-edit"].tap()
        XCTAssertTrue(save.waitForExistence(timeout: 8), app.debugDescription)
        app.descendants(matching: .any)["habit-reading-unit"].buttons["بالدقائق"].tap()
        let target = app.descendants(matching: .any)["habit-target"]
        for _ in 0..<2 { target.buttons.element(boundBy: 0).tap() }   // 15 → 5 minutes (FB-39: minutes step by 5)
        save.tap()
        let over = app.staticTexts["mihbara-goal-left"]
        XCTAssertTrue(over.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(over.label, "تجاوزت وِرد اليوم بـ ٣ دقائق")
        for _ in 0..<3 where !app.buttons["mihbara-goal-edit"].isHittable { app.swipeUp(velocity: .slow) }
        shot(app, "MIH-GOAL-exceeded-L")
        app.terminate()
    }

    func testDeletedBookComesBackFromTheTrash() throws {
        continueAfterFailure = false
        let app = app("home")
        app.launch()
        open(app)
        app.buttons["mihbara-library"].tap()
        let waiting = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mihbara-library-book-' AND label CONTAINS 'كتاب ينتظر'")).firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout: 8), app.debugDescription)
        waiting.press(forDuration: 1.0)
        let delete = app.buttons["mihbara-book-delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), app.debugDescription); delete.tap()
        let confirm = app.buttons["احذف من مكتبتي"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription); confirm.tap()
        XCTAssertTrue(waiting.waitForNonExistence(timeout: 8), app.debugDescription)
        // The delete confirmation belongs to the room, so the library closes behind it; open it again.
        if !app.buttons["mihbara-library-trash"].exists { app.buttons["mihbara-library"].tap() }
        let trash = app.buttons["mihbara-library-trash"]
        XCTAssertTrue(trash.waitForExistence(timeout: 8), app.debugDescription)
        for _ in 0..<6 where !trash.isHittable { app.swipeUp(velocity: .slow) }
        trash.tap()
        let restore = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mihbara-trash-restore-'")).firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "MIH-TRASH-list-L")
        restore.tap()
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-trash-empty"].waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "MIH-TRASH-empty-L")
        app.navigationBars.buttons.firstMatch.tap()
        for _ in 0..<6 where !waiting.exists { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(waiting.waitForExistence(timeout: 8), app.debugDescription)
        app.terminate()
    }

    /// Owner, 10 Nov 2026: «احذف نهائيًا» in the trash erases a deleted book after an explicit confirmation naming it.
    func testDeletedBookCanBeErasedForGoodFromTheTrash() throws {
        continueAfterFailure = false
        let app = app("home")
        app.launch()
        open(app)
        app.buttons["mihbara-library"].tap()
        let waiting = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mihbara-library-book-' AND label CONTAINS 'كتاب ينتظر'")).firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout: 8), app.debugDescription)
        waiting.press(forDuration: 1.0)
        let delete = app.buttons["mihbara-book-delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), app.debugDescription); delete.tap()
        let confirm = app.buttons["احذف من مكتبتي"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription); confirm.tap()
        XCTAssertTrue(waiting.waitForNonExistence(timeout: 8), app.debugDescription)
        if !app.buttons["mihbara-library-trash"].exists { app.buttons["mihbara-library"].tap() }
        let trash = app.buttons["mihbara-library-trash"]
        XCTAssertTrue(trash.waitForExistence(timeout: 8), app.debugDescription)
        for _ in 0..<6 where !trash.isHittable { app.swipeUp(velocity: .slow) }
        trash.tap()
        let purge = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mihbara-trash-purge-'")).firstMatch
        XCTAssertTrue(purge.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "MIH-TRASH-purge-button-L")
        purge.tap()
        // «أبقِه في السلة» keeps the book in the trash; erasing it takes a deliberate slide.
        let erase = app.madarSwipeConfirm
        XCTAssertTrue(erase.waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["madar-swipe-cancel"].firstMatch.tap()
        XCTAssertTrue(erase.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(purge.waitForExistence(timeout: 5), app.debugDescription)
        purge.tap()
        app.slideToConfirm()
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-trash-empty"].waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "MIH-TRASH-after-purge-L")
        app.terminate()
    }

    /// FB-34 (owner, 5 Nov): three plain shelves top to bottom, no desk or notebook; the book card writes in the margin.
    func testThreeShelvesReadingWantFinishedWithoutDesk() throws {
        continueAfterFailure = false
        let app = app("home", fileRow: true)
        app.launchEnvironment["MADAR_UI_MIHBARA_MARGIN_NOTE"] = "1"
        app.launch()
        open(app)
        let reading = app.descendants(matching: .any)["mihbara-shelf-reading"]
        XCTAssertTrue(reading.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["mihbara-notebook"].exists)
        XCTAssertFalse(app.buttons["mihbara-wird-open"].exists)
        shot(app, "FB34-shelves-L")
        let want = app.descendants(matching: .any)["mihbara-shelf-want"], finished = app.descendants(matching: .any)["mihbara-shelf-finished"]
        XCTAssertTrue(want.exists && finished.exists, app.debugDescription)
        XCTAssertLessThan(reading.frame.minY, want.frame.minY); XCTAssertLessThan(want.frame.minY, finished.frame.minY)
        app.swipeUp(velocity: .slow)
        let note = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-shelf-margin-")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(note.label.contains("حاشيتك في صفحة ١٢"), note.label)
        shot(app, "FB34-shelves-s1-L")
        app.buttons["mihbara-library"].tap()
        let book = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mihbara-library-book-' AND label CONTAINS 'ملف قابل للتعديل'")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); book.tap()
        shot(app, "FB34-book-card-L")
        let write = app.descendants(matching: .any)["mihbara-margin-new"]
        for _ in 0..<4 where !(write.exists && write.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(write.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "FB34-book-margin-L")
        app.terminate()
    }

    /// FB-36 (owner, 5 Nov): a book's own cover photo shows on its face in «بين يديك» and the library, and the card
    /// lets the reader change or take it off.
    func testBookCoverPhotoShowsOnTheBookAndCanBeRemoved() throws {
        continueAfterFailure = false
        let app = app("home")
        app.launchEnvironment["MADAR_UI_MIHBARA_COVER"] = "1"
        app.launch()
        open(app)
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-shelf-reading"].waitForExistence(timeout: 10), app.debugDescription)
        shot(app, "FB36-shelves-L")
        let now = app.descendants(matching: .any)["mihbara-reading-now"]
        for _ in 0..<4 where !(now.exists && now.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(now.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "FB36-reading-now-L")
        app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast)
        app.buttons["mihbara-library"].tap()
        let book = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mihbara-library-book-' AND label CONTAINS 'رحلة القراءة'")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "FB36-library-L")
        book.tap()
        let cover = app.buttons["mihbara-cover-button"]
        XCTAssertTrue(cover.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(cover.label, "غلاف الكتاب")
        shot(app, "FB36-book-card-L")
        cover.tap()
        let remove = app.buttons["أزل صورة الغلاف"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["غيّر صورة الغلاف"].exists)
        shot(app, "FB36-cover-menu-L")
        remove.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'mihbara-cover-button' AND label == 'أضف صورة الغلاف'")).firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "FB36-book-card-removed-L")
        app.terminate()
    }

    /// Owner, 30 Oct: a note written on a passage is listed on the book card and edits in a full page with the passage.
    func testMarginNoteEditsInAFullPageWithItsPassage() throws {
        continueAfterFailure = false
        let app = app("home", fileRow: true)
        app.launchEnvironment["MADAR_UI_MIHBARA_MARGIN_NOTE"] = "1"
        app.launch()
        open(app)
        app.buttons["mihbara-library"].tap()
        let book = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mihbara-library-book-' AND label CONTAINS 'ملف قابل للتعديل'")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); book.tap()
        let bookSheetMarker = app.staticTexts["mihbara-book-size"]
        XCTAssertTrue(bookSheetMarker.waitForExistence(timeout: 5), app.debugDescription)
        let note = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mihbara-margin-note-'")).firstMatch
        for _ in 0..<4 where !(note.exists && note.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(note.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "MIH-MARGIN-card-L")
        note.tap()
        let editor = app.textViews["mihbara-margin-text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-margin-passage"].exists, app.debugDescription)
        editor.typeText(" ومعها مثال.")
        shot(app, "MIH-MARGIN-editor-L")
        app.buttons["mihbara-margin-save"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mihbara-margin-note-' AND label CONTAINS 'ومعها مثال'")).firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        app.terminate()
    }

    func testBackProtectsMarginNoteEditsUntilDiscardIsConfirmed() {
        continueAfterFailure = false
        let app = app("home", fileRow: true)
        app.launchEnvironment["MADAR_UI_MIHBARA_MARGIN_NOTE"] = "1"
        app.launch()
        open(app)
        app.buttons["mihbara-library"].tap()
        let book = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mihbara-library-book-' AND label CONTAINS 'ملف قابل للتعديل'")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription)
        book.tap()
        let note = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mihbara-margin-note-'")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 8), app.debugDescription)
        for _ in 0..<4 where !note.isHittable { app.swipeUp(velocity: .slow) }
        note.tap()

        let editor = app.textViews["mihbara-margin-text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 6), app.debugDescription)
        let original = editor.value as? String
        let draft = " نص سيبقى حتى أقرر."
        editor.tap()
        editor.typeText(draft)
        let back = app.buttons["mihbara-margin-back"]
        back.tap()
        let keep = app.alerts.buttons.matching(identifier: "mihbara-margin-keep-editing").firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 5), app.debugDescription)
        keep.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue((editor.value as? String)?.contains(draft) == true, app.debugDescription)

        back.tap()
        let discard = app.alerts.buttons.matching(identifier: "mihbara-margin-discard").firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 5), app.debugDescription)
        discard.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(note.waitForExistence(timeout: 6), app.debugDescription)
        for _ in 0..<4 where !note.isHittable { app.swipeUp(velocity: .slow) }
        note.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertEqual(editor.value as? String, original)
    }

    /// Owner, 30 Oct: the library search also looks inside the text of the books and opens the reader at the match.
    func testLibrarySearchFindsWordsInsideBooks() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL))
        app.launch(); open(app)
        app.buttons["mihbara-library"].tap()
        let field = app.textFields["mihbara-library-search"]
        XCTAssertTrue(field.waitForExistence(timeout: 8), app.debugDescription)
        field.tap(); field.typeText("نافذة")
        let search = app.buttons["mihbara-text-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5), app.debugDescription); search.tap()
        let hit = app.buttons["mihbara-text-hit"].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(hit.label.contains("نافذة"), hit.label)
        shot(app, "MIH-SEARCH-hits-L")
        hit.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 8), "The library closes before the reader opens.")
        XCTAssertTrue(app.buttons["mihbara-reader-close"].waitForExistence(timeout: 20), app.debugDescription)
        shot(app, "MIH-SEARCH-reader-L")
        app.terminate()
    }

    func testLibrarySearchRetriesTheSelectedPDFPageAfterOpenFails() {
        continueAfterFailure = false
        let pdf = fixturePDF(pageTexts: ["First page", "A landmark on the second page"])
        let app = app("missingFile", pdf: pdf)
        app.launchEnvironment["MADAR_UI_MIHBARA_PDF_READY"] = "1"
        app.launchEnvironment["MADAR_UI_MIHBARA_LIBRARY_OPEN_FAILURE_ONCE"] = "1"
        app.launch(); open(app)
        let library = app.buttons["mihbara-library"]
        reach(app, library); library.tap()
        let field = app.textFields["mihbara-library-search"]
        XCTAssertTrue(field.waitForExistence(timeout: 8), app.debugDescription)
        field.tap(); field.typeText("landmark")
        let search = app.buttons["mihbara-text-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5), app.debugDescription)
        search.tap()
        let hit = app.buttons["mihbara-text-hit"].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(hit.label.contains("landmark"), hit.label)
        hit.tap()

        let retry = app.buttons["mihbara-home-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["mihbara-pdf-close"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        retry.tap()
        let page = app.descendants(matching: .any)["mihbara-pdf-page"]
        XCTAssertTrue(page.waitForExistence(timeout: 15), app.debugDescription)
        let label = page.label.replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: "")
        XCTAssertTrue(label.contains("٢ من ٢"), label)
        let close = app.buttons["mihbara-pdf-close"]
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(retry.exists)
    }

    func testLibrarySearchReportsAnUnavailableBookAndOffersRetry() {
        continueAfterFailure = false
        let app = app("missingFile")
        app.launch(); open(app)
        let library = app.buttons["mihbara-library"]
        reach(app, library)
        library.tap()
        let field = app.textFields["mihbara-library-search"]
        XCTAssertTrue(field.waitForExistence(timeout: 8), app.debugDescription)
        field.tap()
        field.typeText("نافذة")
        let search = app.buttons["mihbara-text-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5), app.debugDescription)
        search.tap()
        let incomplete = app.staticTexts["mihbara-text-search-incomplete"]
        XCTAssertTrue(incomplete.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(incomplete.label.contains("كتاب بلا ملف"), incomplete.label)
        XCTAssertFalse(app.staticTexts["mihbara-text-search-none"].exists)
        shot(app, "MIH-SEARCH-unavailable-L")
        let retry = app.buttons["mihbara-text-search-retry"]
        XCTAssertTrue(retry.isHittable, app.debugDescription)
        retry.tap()
        XCTAssertTrue(incomplete.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["mihbara-text-search-none"].exists)
    }

    func testMihbaraRouteRetriesAfterFirstShelfReadFails() throws {
        continueAfterFailure = false
        let app = app("home")
        app.launchEnvironment["MADAR_UI_MIHBARA_ROUTE"] = "madar://mihbara/hadith/today"
        app.launchEnvironment["MADAR_UI_MIHBARA_HOME_READ_FAILURE_ONCE"] = "1"
        app.launch()
        app.buttons["tab-mihbara"].tap()
        let retry = app.buttons["mihbara-home-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10), app.debugDescription)
        shot(app, "M6-route-read-failure-L")
        retry.tap()
        XCTAssertTrue(app.textViews["mihbara-hadith-text"].waitForExistence(timeout: 10), app.debugDescription)
        shot(app, "M6-route-read-recovered-L")
        app.terminate()
    }

    func testMihbaraRouteRemainsPendingAfterItsFirstOpenFails() throws {
        continueAfterFailure = false
        let app = app("home")
        app.launchEnvironment["MADAR_UI_MIHBARA_ROUTE"] = "madar://mihbara/hadith/today"
        app.launchEnvironment["MADAR_UI_MIHBARA_ROUTE_OPEN_FAILURE_ONCE"] = "1"
        app.launch()
        app.buttons["tab-mihbara"].tap()
        let retry = app.buttons["mihbara-home-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10), app.debugDescription)
        shot(app, "M6-route-open-failure-L")
        retry.tap()
        XCTAssertTrue(app.textViews["mihbara-hadith-text"].waitForExistence(timeout: 10), app.debugDescription)
        shot(app, "M6-route-open-recovered-L")
        app.terminate()
    }

    func testMihbaraRootRouteClosesAnOpenHadithSheet() throws {
        continueAfterFailure = false
        let app = app("home")
        app.launchEnvironment["MADAR_UI_MIHBARA_ROUTE"] = "madar://mihbara/hadith/today"
        app.launch()
        app.buttons["tab-mihbara"].tap()
        XCTAssertTrue(app.textViews["mihbara-hadith-text"].waitForExistence(timeout: 15), app.debugDescription)
        app.open(URL(string: "madar://mihbara")!)
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: app.textViews["mihbara-hadith-text"])
        waitForExpectations(timeout: 10)
        app.terminate()
    }

    func testMihbaraRootRouteClosesReaderAndReturnsToShelf() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL))
        app.launch(); open(app)
        let continueBook = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(continueBook.waitForExistence(timeout: 10), app.debugDescription)
        reach(app, continueBook); continueBook.tap()
        let closeReader = app.buttons["mihbara-reader-close"]
        XCTAssertTrue(closeReader.waitForExistence(timeout: 20), app.debugDescription)
        shot(app, "AU-95-mihbara-root-before-L")

        app.open(URL(string: "madar://mihbara")!)

        XCTAssertTrue(closeReader.waitForNonExistence(timeout: 10), app.debugDescription)
        let returnedBook = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(returnedBook.waitForExistence(timeout: 10), app.debugDescription)
        shot(app, "AU-95-mihbara-root-after-L")
        app.terminate()
    }

    func testMihbaraRootRouteClosesLibraryAndReturnsToShelf() throws {
        continueAfterFailure = false
        let app = app("home")
        app.launch(); open(app)
        let library = app.buttons["mihbara-library"]
        reach(app, library); library.tap()
        let search = app.textFields["mihbara-library-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10), app.debugDescription)

        app.open(URL(string: "madar://mihbara")!)

        XCTAssertTrue(search.waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(library.waitForExistence(timeout: 10), app.debugDescription)
        reach(app, library)
        XCTAssertTrue(library.isHittable, app.debugDescription)
        app.terminate()
    }

    func testMihbaraRootWaitsForMarginNoteDraftThenReturnsAfterSave() throws {
        continueAfterFailure = false
        let app = app("home", fileRow: true)
        app.launchEnvironment["MADAR_UI_MIHBARA_MARGIN_NOTE"] = "1"
        app.launchEnvironment["MADAR_UI_MIHBARA_ROOT_ROUTE_HARNESS"] = "1"
        app.launch(); open(app)
        app.buttons["mihbara-library"].tap()
        let book = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mihbara-library-book-' AND label CONTAINS 'ملف قابل للتعديل'")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); book.tap()
        let bookSheetMarker = app.staticTexts["mihbara-book-size"]
        XCTAssertTrue(bookSheetMarker.waitForExistence(timeout: 5), app.debugDescription)
        let note = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mihbara-margin-note-'")).firstMatch
        for _ in 0..<4 where !(note.exists && note.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(note.waitForExistence(timeout: 8), app.debugDescription); note.tap()
        let editor = app.textViews["mihbara-margin-text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8), app.debugDescription)
        let draft = " مسودة الجذر"
        editor.tap(); editor.typeText(draft)
        let rootRoute = app.buttons["mihbara-margin-root-route"]
        XCTAssertTrue(rootRoute.waitForExistence(timeout: 5), app.debugDescription)
        rootRoute.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "The root request must wait for an unsaved passage note.\n" + app.debugDescription)
        XCTAssertTrue((editor.value as? String)?.contains(draft) == true, app.debugDescription)
        app.buttons["mihbara-margin-save"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(bookSheetMarker.waitForNonExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-add-paper"].waitForExistence(timeout: 15), app.debugDescription)
        app.terminate()
    }

    func testMihbaraRootWaitsForReaderPageNoteDraftThenReturnsAfterSave() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL))
        app.launchEnvironment["MADAR_UI_MIHBARA_ROOT_ROUTE_HARNESS"] = "1"
        app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        useReaderMode(app, "scroll")
        let paragraph = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "القراءة باب يدخل")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 20), app.debugDescription)
        sleep(1)
        paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.15)).press(forDuration: 1.2)
        let wordNote = app.buttons["mihbara-word-note"]
        XCTAssertTrue(wordNote.waitForExistence(timeout: 8), app.debugDescription); wordNote.tap()
        let editor = app.textViews["mihbara-note-text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8), app.debugDescription)
        let draft = " مسودة رابط جذر القارئ"
        editor.tap(); editor.typeText(draft)
        let rootRoute = app.buttons["mihbara-page-note-root-route"]
        XCTAssertTrue(rootRoute.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(rootRoute.isHittable, app.debugDescription); rootRoute.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue((editor.value as? String)?.contains(draft) == true, app.debugDescription)
        app.buttons["mihbara-note-save"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-reader-close"].waitForNonExistence(timeout: 15), app.debugDescription)
        let addPaper = app.buttons["mihbara-add-paper"]
        XCTAssertTrue(addPaper.waitForExistence(timeout: 15), app.debugDescription)
        app.terminate()
    }

    func testMihbaraPaperIndexRootRouteWaitsForUnsavedChapterUntilDiscard() {
        continueAfterFailure = false
        let app = app("empty", paperIndex: true)
        app.launchEnvironment["MADAR_UI_MIHBARA_ROOT_ROUTE_HARNESS"] = "1"
        app.launch(); open(app)
        app.buttons["mihbara-add-paper"].tap()
        app.descendants(matching: .any)["mihbara-add-source-paper"].tap()
        let title = app.textFields["mihbara-paper-title"]
        let chapter = app.textFields["mihbara-paper-chapter-title-0"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(chapter.waitForExistence(timeout: 10), app.debugDescription)
        title.tap(); title.typeText("عنوان كتاب لم يُحفظ")
        if app.toolbars.buttons["تمّ"].exists { app.toolbars.buttons["تمّ"].tap() }
        chapter.tap(); chapter.typeText(" تعديل لم يُحفظ")
        if app.toolbars.buttons["تمّ"].exists { app.toolbars.buttons["تمّ"].tap() }
        let root = app.buttons["mihbara-paper-root-route"]
        XCTAssertTrue(root.waitForExistence(timeout: 8), app.debugDescription)
        if !root.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(root.isHittable, app.debugDescription); root.tap()
        XCTAssertTrue((title.value as? String)?.contains("عنوان كتاب لم يُحفظ") == true, app.debugDescription)
        XCTAssertTrue(chapter.waitForExistence(timeout: 5), "The root route must wait for an unsaved paper index.\n" + app.debugDescription)
        XCTAssertTrue((chapter.value as? String)?.contains("تعديل لم يُحفظ") == true, app.debugDescription)

        let back = app.buttons["mihbara-paper-back"]
        if !back.isHittable { app.swipeDown(velocity: .slow) }
        back.tap()
        let discard = app.buttons.matching(identifier: "mihbara-paper-discard").firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 8), app.debugDescription); discard.tap()
        XCTAssertTrue(app.buttons["mihbara-add-paper"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertFalse(app.buttons["mihbara-add-source-paper"].exists, "After an explicit discard, the queued root route closes the add-book flow.")
        app.terminate()
    }

    func testGoodreadsDraftWaitsForRootRouteAndKeepsPreviewChoicesAfterBack() {
        continueAfterFailure = false
        let csv = "Book Id,Title,Author,Additional Authors,ISBN,ISBN13,My Rating,Exclusive Shelf,Date Read,Read Count,My Review,Private Notes,Number of Pages,Year Published,Date Added,Bookshelves\r\n"
            + "9910,رحلة القراءة,من مكتبتك,,,,4,read,2025/02/01,1,,,,2025,,\r\n"
        let app = app("home")
        app.launchEnvironment["MADAR_UI_MIHBARA_ROOT_ROUTE_HARNESS"] = "1"
        app.launchEnvironment["MADAR_UI_MIHBARA_IMPORT_GOODREADS"] = Data(csv.utf8).base64EncodedString()
        app.launch(); open(app)
        app.buttons["mihbara-add-paper"].tap()

        let importButton = app.buttons["mihbara-goodreads-import"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 20), app.debugDescription)
        let cutoff = app.descendants(matching: .any)["mihbara-goodreads-cutoff-year"]
        XCTAssertTrue(cutoff.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(cutoff.label.contains("٢٠٢٤"), cutoff.label)
        app.buttons["سنة أحدث"].tap()
        let matchMenu = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-goodreads-match-")).firstMatch
        XCTAssertTrue(matchMenu.waitForExistence(timeout: 8), app.debugDescription)
        matchMenu.tap()
        let update = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "حدّث")).firstMatch
        XCTAssertTrue(update.waitForExistence(timeout: 5), app.debugDescription)
        update.tap()
        let selectedMatch = app.staticTexts["سيُحدّث الكتاب الموجود"]
        XCTAssertTrue(selectedMatch.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(cutoff.label.contains("٢٠٢٥"), cutoff.label)

        let root = app.buttons["mihbara-goodreads-root-route"]
        XCTAssertTrue(root.waitForExistence(timeout: 8), app.debugDescription)
        root.tap()
        XCTAssertTrue(importButton.waitForExistence(timeout: 5), "The root route must wait while the Goodreads CSV is staged.\n" + app.debugDescription)
        XCTAssertTrue(selectedMatch.exists, app.debugDescription)
        XCTAssertTrue(cutoff.label.contains("٢٠٢٥"), cutoff.label)

        app.buttons["mihbara-goodreads-back"].tap()
        XCTAssertTrue(app.buttons["mihbara-add-source-goodreads"].waitForExistence(timeout: 8), app.debugDescription)
        let reopen = app.buttons["mihbara-goodreads-reopen"]
        reach(app, reopen); reopen.tap()
        XCTAssertTrue(importButton.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["سيُحدّث الكتاب الموجود"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(cutoff.label.contains("٢٠٢٥"), cutoff.label)

        app.buttons["mihbara-goodreads-back"].tap()
        let discard = app.buttons["mihbara-goodreads-discard"]
        reach(app, discard); discard.tap()
        let confirmation = app.buttons.matching(identifier: "mihbara-goodreads-discard-confirm").firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5), app.debugDescription)
        confirmation.tap()
        XCTAssertTrue(app.buttons["mihbara-add-paper"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertFalse(app.buttons["mihbara-add-source-goodreads"].exists,
                       "After explicitly discarding the staged CSV, the queued root route closes the add-book flow.")
        app.terminate()
    }

    func testMihbaraReaderQuoteDraftWaitsForRoomLinkUntilClosed() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL))
        app.launchEnvironment["MADAR_UI_MIHBARA_ROOT_ROUTE_HARNESS"] = "1"
        app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        useReaderMode(app, "pages")
        let paragraph = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "القراءة باب يدخل")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 20), app.debugDescription)
        paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.15)).press(forDuration: 1.2)
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-word-card"].waitForExistence(timeout: 8), app.debugDescription)
        app.buttons["mihbara-highlight-yellow"].tap()
        app.buttons["mihbara-quote-card-open"].tap()
        let preview = app.descendants(matching: .any)["mihbara-quote-card-preview"]
        let editor = app.textViews["mihbara-quote-card-text"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(editor.waitForExistence(timeout: 8), app.debugDescription)
        editor.tap(); editor.typeText(" تجربة محفوظة مؤقتًا")
        if app.buttons["mihbara-quote-card-done"].exists { app.buttons["mihbara-quote-card-done"].tap() }
        let root = app.buttons["mihbara-quote-card-root-route"]
        XCTAssertTrue(root.waitForExistence(timeout: 8), app.debugDescription); root.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "The reader root link must wait while the quote card has edits.\n" + app.debugDescription)
        XCTAssertTrue((editor.value as? String)?.contains("تجربة محفوظة مؤقتًا") == true, app.debugDescription)
        app.buttons["mihbara-quote-card-close"].tap()
        XCTAssertTrue(app.buttons["mihbara-reader-close"].waitForNonExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-add-paper"].waitForExistence(timeout: 12), app.debugDescription)
        app.terminate()
    }

    func testMihbaraHadithRouteArrivingFromCustomizeCoverOpensInVisibleRoom() {
        continueAfterFailure = false
        let app = app("home")
        app.launch(); open(app)
        app.open(URL(string: "madar://mihbara/hadith/today")!)
        XCTAssertTrue(app.textViews["mihbara-hadith-text"].waitForExistence(timeout: 20), app.debugDescription)
        app.terminate()
    }

    /// Owner 22 Nov 2026 (mockup «ب», approved): a deleted note stays in its place, struck through, with «تراجع» on it;
    /// undo from the row brings the note back where it was.
    func testDeletedNoteOffersUndoInItsOwnRow() throws {
        continueAfterFailure = false
        let app = app("home"); app.launchEnvironment["MADAR_UI_MIHBARA_MULTIPLE_NOTES"] = "1"; app.launch(); open(app)
        // The notebook is reached by its link since FB-34; an unknown note id opens the list itself.
        app.open(URL(string: "madar://mihbara/notebook/\(UUID().uuidString)")!)
        let notes = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier != %@", "mihbara-note-", "mihbara-note-add"))
        XCTAssertTrue(notes.firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        let count = notes.count
        let target = notes.firstMatch, targetID = target.identifier
        target.tap()
        let delete = app.buttons["mihbara-note-delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), app.debugDescription); delete.tap()
        let confirmation = app.alerts["احذف هذه الملاحظة؟"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5)); confirmation.buttons["احذف"].tap()
        let ghost = app.descendants(matching: .any)["mihbara-undo"]
        XCTAssertTrue(ghost.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(ghost.staticTexts["حُذفت الملاحظة"].exists, app.debugDescription)
        XCTAssertFalse(app.buttons[targetID].exists, "The deleted note is shown only as its struck-through row.")
        XCTAssertEqual(notes.count, count - 1, app.debugDescription)
        shot(app, "OWNER-22nov-note-undo-in-row-L")
        ghost.buttons["undo-button"].tap()
        XCTAssertTrue(app.buttons[targetID].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(notes.count, count, app.debugDescription)
        XCTAssertFalse(ghost.exists, app.debugDescription)
    }

    /// Handwritten legacy Turath EPUB: one chapter, no noteref link, two complete note paragraphs.
    /// Its immutable content is enriched only in the reader DOM; no converter or owner file is used.
    func testLegacyTurathPageNotesOpenWithoutReimportingTheBook() throws {
        continueAfterFailure = false
        let bytes = try XCTUnwrap(Data(base64Encoded: """
            UEsDBBQAAAAAAE2BW11vYassFAAAABQAAAAIAAAAbWltZXR5cGVhcHBsaWNhdGlvbi9lcHViK3ppcFBLAwQUAAAACABNgVtdnKtv
            WZcAAADdAAAAFgAAAE1FVEEtSU5GL2NvbnRhaW5lci54bWxVjsEKwjAQRH8l5Cpt9BqSCIJnBb9gTbcaTLJLkor+vUWk6m1gHm/G
            bB8pijuWGihbuenXcuuMp9wgZCz/jZjZXK2cStYENVSdIWHVzWtizAP5KWFu+o3pRSKdKURtDBHrN4pxirFjaFcrD/vd8aQY/A0u
            2BOPUiQcAnTtyWglMMfgoc1HFOGZa/dBV/OSVM6oH79adt0LUEsDBBQAAAAIAE2BW12N3OidfAEAAIoCAAARAAAAT0VCUFMvcGFj
            a2FnZS5vcGaNUt2K3CAUfhXxthgzU9iFkLgv0aveiZ4kUjVWT3ZmbguFsi9StqWUQh8meZsas53dvVsQVM73d462d2dnyT3EZCbf
            0UNV0zvRBqk+yQFIrvnU0RExNJyfTqfK6NBXUxz4sa5v+RR6uoMara64MEdbMFpxsODAY+KH6sDps9H7bERmbz7PwIzOCNMbiB01
            ugg2VvqhozJS0TpAqSVK0WrVPGOJ0QUu5ugblxGxSRePI6BRzMIg1YXhHCWOzE8IqeWv6EUNDVoQy6/12/J9+bs+kOXH8icff5L1
            y/J7fVi/Lo+FtwM3yhZszrMRMpbK9V5ykhCnABEvHdUKIbrUuElvhjnosT7esEPNjrcf6rop62PLN5rYt71LJ73pIaFoDYIrbXp5
            T8kYoS/H6jyis5Q40EYyvATIkwrBGiUxD5eX8rvzBnmKYyDtIvyFqPovqd4uyLek13wpGA8k5O5ZNhoipO1xmTYRFJZnjmjpbpmd
            suvuV2QKOe9Pf038A1BLAwQUAAAACABNgVtdPzCM7b0AAAD3AAAADwAAAE9FQlBTL25hdi54aHRtbFWOTQrCMBBGrxJygI4/C2mZ
            5i6pjbYQm1Cj1aUgCl5EXLgQEfEmk9uYmJWbGRje+77Bxq002610ty5545wtAIZhyIZpZvoljPM8h11keIIKZTfVH9nWdvFjJ6PR
            DIxdc6Zltyy57LnARslaoGudVoKu/ugP/kwPeiKkG0IiKlPvBXZyy2JB4fZWldyZeYgwWqBuBUrW9GpR8nmWHhL08ge6043RlV70
            9qewP/5CNwQZgqMDUYYQG2aqgOiKL1BLAwQUAAAACABNgVtdrpsFeRoBAACRAQAADQAAAE9FQlBTL2MueGh0bWxVkE1uwjAQha9i
            eU9M20UFcnwXg12IFBIruA1dQgNU3KIrfiREEUW0N5m5DWMsVe3GY42/ee+N5dCPcjYZ5cU45UPvXVeIuq6T+iEpq4G463Q6YhIY
            HqGudc+9f2Rm3NONvW+3H0XpxpyZrEp55Wkm18Ug5briSg6tNkr6zOdWwRmnsIctgzWc4YILqj+4gq0UEZAi4r3SvCrpFM5hhwuG
            b7AjdMNwBgdc4ZzBBme4ogci1kHuROA7HOFAdZlI4ZQ02Qvr53pMG4600VXL6YFtFaW3lLUqc5tyU/ZbtjCxdzP8YBRwDV8h1a9d
            uM5hj1Oy+IZtlCd4CZ/B/QQXOBIR0mDDsMHmjwhFbYiiYVKLo4Ki0Rm3FOGb1RVQSwECFAMUAAAAAABNgVtdb2GrLBQAAAAUAAAA
            CAAAAAAAAAAAAAAAgAEAAAAAbWltZXR5cGVQSwECFAMUAAAACABNgVtdnKtvWZcAAADdAAAAFgAAAAAAAAAAAAAAgAE6AAAATUVU
            QS1JTkYvY29udGFpbmVyLnhtbFBLAQIUAxQAAAAIAE2BW12N3OidfAEAAIoCAAARAAAAAAAAAAAAAACAAQUBAABPRUJQUy9wYWNr
            YWdlLm9wZlBLAQIUAxQAAAAIAE2BW10/MIztvQAAAPcAAAAPAAAAAAAAAAAAAACAAbACAABPRUJQUy9uYXYueGh0bWxQSwECFAMU
            AAAACABNgVtdrpsFeRoBAACRAQAADQAAAAAAAAAAAAAAgAGaAwAAT0VCUFMvYy54aHRtbFBLBQYAAAAABQAFADEBAADfBAAAAAA=
            """, options: .ignoreUnknownCharacters))
        let app = app("reader", epub: bytes)
        app.launch(); open(app)
        let read = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "ابدأ القراءة")).firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8)); reach(app, read); read.tap()
        let link = app.links["حواشي الصفحة"]
        XCTAssertTrue(link.waitForExistence(timeout: 12), app.debugDescription); link.tap()
        let note = app.staticTexts["mihbara-footnote-text"]
        XCTAssertTrue(note.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(note.label.contains("حاشية قديمة محفوظة"))
        XCTAssertTrue(note.label.contains("سطر مكمل للحاشية بلا فقد"))
        shot(app, "OR-28-legacy-turath-notes-L")
        app.buttons["mihbara-footnote-close"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "متن كتاب قديم بقي كما استوردته")).firstMatch.exists)
    }

    func testUnavailableFileExplainsItsStateWithoutOfferingAPaperPositionSave() throws {
        continueAfterFailure = false
        let app = app("missingFile"); app.launch(); open(app)
        let read = app.buttons["mihbara-book-continue"]; reach(app, read); read.tap()
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-book-file-unavailable"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["mihbara-book-page"].exists)
        XCTAssertFalse(app.buttons["mihbara-book-save-position"].exists)
        shot(app, "Final-missing-book-L")
        app.buttons["mihbara-book-mark-finished"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-book-file-unavailable"].waitForNonExistence(timeout: 10))
    }
    func testMissingPDFRestoresToItsOriginalBookAndOpens() {
        continueAfterFailure = false
        let app = app("missingFile", pdf: fixturePDF())
        app.launch(); open(app)
        let continueBook = app.buttons["mihbara-book-continue"]
        reach(app, continueBook); continueBook.tap()
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-book-file-unavailable"].waitForExistence(timeout: 8), app.debugDescription)
        let restore = app.buttons["mihbara-book-file-restore-detail"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5), app.debugDescription)
        shot(app, "M6-J27-file-missing-L")
        restore.tap()

        let confirm = app.buttons["mihbara-import-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.staticTexts["كتاب بلا ملف"].firstMatch.exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "يعود هذا الملف إلى")).firstMatch.exists, app.debugDescription)
        reach(app, confirm); shot(app, "M6-J27-file-restore-preview-L"); confirm.tap()
        keepPDF(app)

        let restoredReader = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(restoredReader.waitForExistence(timeout: 15), app.debugDescription)
        restoredReader.tap()
        XCTAssertTrue(app.buttons["mihbara-pdf-close"].waitForExistence(timeout: 15), app.debugDescription)
        let page = app.descendants(matching: .any)["mihbara-pdf-page"]
        XCTAssertTrue(page.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(page.label.replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: "").contains("١ من ١"), page.label)
        app.buttons["mihbara-pdf-close"].tap()
        let library = app.buttons["mihbara-library"]; reach(app, library); library.tap()
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-library-book-"))
        XCTAssertEqual(rows.count, 1, "Restoring the exact file must keep one copy of its original book.")
        XCTAssertTrue(rows.firstMatch.label.contains("كتاب بلا ملف"), rows.firstMatch.label)
    }

    func testMissingEPUBRestoresToItsOriginalBookAndOpens() throws {
        continueAfterFailure = false
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let epub = try Data(contentsOf: url)
        let app = app("missingFile", epub: epub)
        app.launchEnvironment["MADAR_UI_MIHBARA_IMPORT_EPUB"] = epub.base64EncodedString()
        app.launch(); open(app)
        let continueBook = app.buttons["mihbara-book-continue"]
        reach(app, continueBook); continueBook.tap()
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-book-file-unavailable"].waitForExistence(timeout: 8), app.debugDescription)
        let restore = app.buttons["mihbara-book-file-restore-detail"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5), app.debugDescription)
        shot(app, "M6-J27-epub-missing-L")
        restore.tap()

        let confirm = app.buttons["mihbara-epub-import-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 35), app.debugDescription)
        XCTAssertTrue(app.staticTexts["كتاب بلا ملف"].firstMatch.exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "يعود هذا الملف إلى")).firstMatch.exists, app.debugDescription)
        shot(app, "M6-J27-epub-restore-preview-L"); confirm.tap()

        let restoredReader = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(restoredReader.waitForExistence(timeout: 15), app.debugDescription)
        restoredReader.tap()
        XCTAssertTrue(app.buttons["mihbara-reader-close"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.staticTexts["كتاب بلا ملف"].firstMatch.exists, app.debugDescription)
        let closeReader = app.buttons["mihbara-reader-close"]
        closeReader.tap()
        XCTAssertTrue(closeReader.waitForNonExistence(timeout: 10), app.debugDescription)
        let library = app.buttons["mihbara-library"]; reach(app, library); library.tap()
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-library-book-"))
        XCTAssertEqual(rows.count, 1, "Restoring the exact EPUB must keep one copy of its original book.")
        XCTAssertTrue(rows.firstMatch.label.contains("كتاب بلا ملف"), rows.firstMatch.label)
    }

    func testMihbaraPendingLibraryRenameRouteOpensAfterAlertCloses() {
        continueAfterFailure = false
        let app = app("home")
        app.launchEnvironment["MADAR_UI_MIHBARA_LIBRARY_ACTION_ROUTE_HARNESS"] = "1"
        app.launch()
        open(app)
        let library = app.buttons["mihbara-library"]
        reach(app, library); library.tap()

        let action = app.buttons["ui-test-mihbara-rename-then-route"]
        XCTAssertTrue(action.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(action.isHittable, app.debugDescription); action.tap()
        let rename = app.alerts["اسم الكتاب"]
        XCTAssertTrue(rename.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.textViews["mihbara-hadith-text"].exists, "The route waits for the active library action to close.")
        rename.buttons["إلغاء"].tap()
        XCTAssertTrue(app.textViews["mihbara-hadith-text"].waitForExistence(timeout: 15), app.debugDescription)
        app.terminate()
    }

    func testCancellingGoodreadsPickerReturnsWithoutAnError() {
        continueAfterFailure = false
        let app = app("empty"); app.launch(); open(app)
        let addBook = app.buttons["mihbara-add-paper"]
        reach(app, addBook); addBook.tap()
        let source = app.buttons["mihbara-add-source-goodreads"]
        XCTAssertTrue(source.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "M6-V16-goodreads-cancel-before-L")
        source.tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "إلغاء"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 12), app.debugDescription)
        cancel.tap()
        XCTAssertTrue(source.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.alerts.firstMatch.exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts["لا يوجد ملف وصل مؤخرًا"].exists, app.debugDescription)
        shot(app, "M6-V16-goodreads-cancel-after-L")
    }

    func testRemovingPDFKeepsTheBookButClearsUndo() {
        continueAfterFailure = false
        let app = app("empty", pdf: fixturePDF())
        app.launch(); open(app)
        app.buttons["mihbara-add-paper"].tap()
        let importButton = app.buttons["mihbara-import-confirm"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 20), app.debugDescription)
        reach(app, importButton); importButton.tap(); keepPDF(app)

        let library = app.buttons["mihbara-library"]; reach(app, library); library.tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-library-book-"))
            .containing(NSPredicate(format: "label CONTAINS %@", "نسخة الملف")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.press(forDuration: 1.2)
        let remove = app.buttons["mihbara-book-file-remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5), app.debugDescription); remove.tap()
        let confirm = app.buttons["احذف ملف الكتاب"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "لا تراجع")).firstMatch.exists, app.debugDescription)
        confirm.tap()
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-book-file-unavailable"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-book-file-restore-detail"].exists, app.debugDescription)
        app.buttons["تمّ"].tap()
        XCTAssertFalse(app.buttons["mihbara-undo"].exists, "The file removal must clear the previous import's undo toast.")
        let reopenedLibrary = app.buttons["mihbara-library"]; reach(app, reopenedLibrary); reopenedLibrary.tap()
        let retainedRows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-library-book-"))
        XCTAssertEqual(retainedRows.count, 1)
        XCTAssertTrue(retainedRows.firstMatch.label.contains("نسخة الملف"), retainedRows.firstMatch.label)
    }

    private func fixturePDF(pageTexts: [String] = ["نسخة الملف الأصلية\n\nيُستعاد الملف إلى سجل الكتاب نفسه."]) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "نسخة الملف", kCGPDFContextAuthor as String: "اختبار المحبرة"]
        return UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400), format: format).pdfData { canvas in
            let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .right
            for text in pageTexts {
                canvas.beginPage()
                (text as NSString).draw(in: CGRect(x: 22, y: 30, width: 256, height: 330), withAttributes: [.font: UIFont.systemFont(ofSize: 22), .foregroundColor: UIColor.darkText, .paragraphStyle: paragraph])
            }
        }
    }
    private func keepPDF(_ app: XCUIApplication) {
        let keep = app.alerts.buttons["أبقه PDF"].firstMatch
        if keep.waitForExistence(timeout: 15) { keep.tap() }
    }
    /// M6-PK (owner, 30 Oct 2026): a finger draws on a PDF page, the drawing is saved beside the book and is there
    /// again when the book reopens; «امسح» clears the page.
    /// Siri's «أكمل القراءة» opens `madar://mihbara/continue`; the room opens the book on the stand without another tap.
    func testContinueRouteOpensTheBookOnTheStand() {
        continueAfterFailure = false
        let app = app("missingFile", storeID: UUID().uuidString, pdf: fixturePDF())
        app.launchEnvironment["MADAR_UI_MIHBARA_PDF_READY"] = "1"
        app.launchEnvironment["MADAR_UI_MIHBARA_ROUTE"] = "madar://mihbara/continue"
        app.launch()
        app.buttons["tab-mihbara"].tap()
        XCTAssertTrue(app.buttons["mihbara-pdf-ink"].waitForExistence(timeout: 20), app.debugDescription)
        shot(app, "M6-SIRI-continue-L")
    }

    func testPDFDrawingFailureKeepsReaderOpenUntilRetrySavesTheInk() {
        assertDrawingFailureRecovers(rootRoute: false)
    }

    func testPDFRootRouteWaitsForInkSaveAndRetry() {
        assertDrawingFailureRecovers(rootRoute: true)
    }

    private func assertDrawingFailureRecovers(rootRoute: Bool) {
        continueAfterFailure = false
        let app = app("missingFile", storeID: UUID().uuidString, pdf: fixturePDF())
        app.launchEnvironment["MADAR_UI_MIHBARA_PDF_READY"] = "1"
        app.launchEnvironment["MADAR_UI_MIHBARA_INK_SAVE_FAIL_ONCE"] = "1"
        if rootRoute { app.launchEnvironment["MADAR_UI_MIHBARA_ROOT_ROUTE_HARNESS"] = "1" }
        app.launch(); open(app)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "The settings search keyboard must not cover the room.")
        let continueBook = app.buttons["mihbara-book-continue"]
        func openVisibleBook() {
            XCTAssertTrue(continueBook.waitForExistence(timeout: 10), app.debugDescription)
            for _ in 0..<12 {
                let frame = continueBook.frame
                if frame.height > 0, frame.midY > 100, frame.midY < app.frame.maxY - 160 { break }
                if frame.midY <= 100 { app.swipeDown(velocity: .slow) }
                else { app.swipeUp(velocity: .slow) }
            }
            shot(app, "OWNER-pdf-visible-book-before-open-L")
            XCTAssertGreaterThan(continueBook.frame.midY, 100)
            XCTAssertLessThan(continueBook.frame.midY, app.frame.maxY - 160)
            // Verify the real touch; retained native navigation hosts can report false AX hittability.
            continueBook.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        openVisibleBook()
        let pen = app.buttons["mihbara-pdf-ink"]
        XCTAssertTrue(pen.waitForExistence(timeout: 15), app.debugDescription)
        pen.tap()
        let content = app.descendants(matching: .any)["mihbara-pdf-content"]
        let start = content.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.35))
        start.press(forDuration: 0.05, thenDragTo: content.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.45)))
        app.buttons["mihbara-pdf-ink-done"].tap()
        app.buttons[rootRoute ? "mihbara-pdf-root-route" : "mihbara-pdf-close"].tap()
        let retry = app.alerts["قارئ PDF"].buttons["mihbara-reading-save-retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "لم يُحفظ الرسم")).firstMatch.exists)
        shot(app, "OWNER-pdf-ink-save-failure-L")
        retry.tap()
        XCTAssertTrue(pen.waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(continueBook.waitForExistence(timeout: 10), app.debugDescription)
        if rootRoute { shot(app, "OWNER-pdf-root-returned-to-shelf-L") }
        openVisibleBook()
        XCTAssertTrue(pen.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(pen.value as? String, "١", "Retry persists the drawing before the reader closes.")
        shot(app, "OWNER-pdf-ink-save-recovered-L")
        app.terminate()
    }

    func testDrawingOnAPDFPageStaysWithTheBook() {
        continueAfterFailure = false
        let storeID = UUID().uuidString
        let app = app("missingFile", storeID: storeID, pdf: fixturePDF())
        app.launchEnvironment["MADAR_UI_MIHBARA_PDF_READY"] = "1"
        app.launch(); open(app)
        let continueBook = app.buttons["mihbara-book-continue"]
        reach(app, continueBook); continueBook.tap()
        let pen = app.buttons["mihbara-pdf-ink"]
        XCTAssertTrue(pen.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(pen.value as? String, "٠")
        pen.tap()
        XCTAssertTrue(app.buttons["mihbara-pdf-ink-done"].waitForExistence(timeout: 5), app.debugDescription)
        let content = app.descendants(matching: .any)["mihbara-pdf-content"]
        let start = content.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.35))
        start.press(forDuration: 0.05, thenDragTo: content.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.45)))
        app.buttons["mihbara-pdf-ink-tool-marker"].tap()
        let mark = content.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.55))
        mark.press(forDuration: 0.05, thenDragTo: content.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.55)))
        XCTAssertTrue(app.buttons["mihbara-pdf-ink-clear"].isEnabled, app.debugDescription)
        // Undo takes back the marker line only; the pen line stays, so undo is still available, then the marker is redrawn.
        let undo = app.buttons["mihbara-pdf-ink-undo"]
        XCTAssertTrue(undo.isEnabled, app.debugDescription)
        undo.tap()
        XCTAssertTrue(undo.isEnabled, app.debugDescription)
        mark.press(forDuration: 0.05, thenDragTo: content.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.55)))
        shot(app, "M6-PK-drawing-L")
        // A two-finger pinch while drawing zooms the page; the lines scale with it and the tools stay usable.
        content.pinch(withScale: 1.6, velocity: 1)
        shot(app, "M6-PK-zoomed-L")
        XCTAssertTrue(app.buttons["mihbara-pdf-ink-clear"].isEnabled, app.debugDescription)
        app.buttons["mihbara-pdf-ink-done"].tap()
        XCTAssertTrue(app.buttons["mihbara-pdf-ink"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["mihbara-pdf-ink"].value as? String, "١", app.debugDescription)
        app.buttons["mihbara-pdf-close"].tap()

        // Reopened from the store: the drawing is still on the page.
        reach(app, continueBook); continueBook.tap()
        XCTAssertTrue(pen.waitForExistence(timeout: 15), app.debugDescription)
        let saved = NSPredicate(format: "value == %@", "١")
        expectation(for: saved, evaluatedWith: pen); waitForExpectations(timeout: 8)
        shot(app, "M6-PK-reopened-L")
        pen.tap()
        app.buttons["mihbara-pdf-ink-clear"].tap()
        app.buttons["mihbara-pdf-ink-done"].tap()
        XCTAssertEqual(app.buttons["mihbara-pdf-ink"].value as? String, "٠", app.debugDescription)
    }

    private func app(_ fixture: String, epub: Data? = nil, paperIndex: Bool = false, storeID: String? = nil, pdf: Data? = nil, fileRow: Bool = false, fileNearEnd: Bool = false, readingLocatorFailures: Int = 0, readingLocatorFailureOnClose: Bool = false, readingSessionSaveFailureOnce: Bool = false) -> XCUIApplication {
        let app = XCUIApplication(); app.launchEnvironment = ["MADAR_UI_STORE_ID":storeID ?? UUID().uuidString,"MADAR_UI_MIHBARA_FIXTURE":fixture,"MADAR_UI_NOW":"2026-10-17T12:00:00+03:00","MADAR_UI_SIZE":"L","MADAR_UI_THEME":"light"]
        if let epub { app.launchEnvironment["MADAR_UI_MIHBARA_EPUB_BASE64"] = epub.base64EncodedString() }
        if let pdf { app.launchEnvironment["MADAR_UI_MIHBARA_IMPORT_PDF"] = pdf.base64EncodedString() }
        if paperIndex { app.launchEnvironment["MADAR_UI_MIHBARA_PAPER_INDEX_FIXTURE"] = "1" }
        if fileRow || fileNearEnd { app.launchEnvironment["MADAR_UI_MIHBARA_FILE_ROW"] = "1" }
        if fileNearEnd { app.launchEnvironment["MADAR_UI_MIHBARA_FILE_NEAR_END"] = "1" }
        if readingLocatorFailures > 0 { app.launchEnvironment["MADAR_UI_MIHBARA_LOCATOR_FAIL_COUNT"] = String(readingLocatorFailures) }
        if readingLocatorFailureOnClose { app.launchEnvironment["MADAR_UI_MIHBARA_LOCATOR_FAIL_ON_CLOSE"] = "1" }
        if readingSessionSaveFailureOnce { app.launchEnvironment["MADAR_UI_MIHBARA_SESSION_SAVE_FAIL_ONCE"] = "1" }
        return app
    }
    private func open(_ app: XCUIApplication) {
        let customize = app.buttons["tab-customize"]; XCTAssertTrue(customize.waitForExistence(timeout:20)); customize.tap()
        let search = app.textFields["settings-search"]; XCTAssertTrue(search.waitForExistence(timeout:10)); search.tap(); search.typeText("المحبرة")
        let door = app.buttons["mihbara-open"]; XCTAssertTrue(door.waitForExistence(timeout:5)); door.tap()
        XCTAssertTrue(app.buttons["mihbara-add-paper"].waitForExistence(timeout:10), app.debugDescription)
    }
    private func useReaderMode(_ app: XCUIApplication, _ mode: String) {
        let settings = app.buttons["mihbara-reader-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout:8), app.debugDescription); settings.tap()
        let modeButton = app.buttons["mihbara-reader-mode-\(mode)"]
        XCTAssertTrue(modeButton.waitForExistence(timeout:5), app.debugDescription)
        if !modeButton.isSelected { modeButton.tap(); XCTAssertTrue(modeButton.waitForSelection(timeout:5), app.debugDescription) }
        let close = app.buttons["mihbara-reader-settings-close"]
        XCTAssertTrue(close.waitForExistence(timeout:5), app.debugDescription); close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout:5), app.debugDescription)
    }
    /// FB-32 (owner): the undo line appears only after a deletion, never after a save.
    private func noUndo(_ app: XCUIApplication) {
        let button = app.descendants(matching: .any)["mihbara-undo"].buttons["undo-button"]
        XCTAssertFalse(button.waitForExistence(timeout: 2), app.debugDescription)
    }
    private func undo(_ app: XCUIApplication) {
        let button = app.descendants(matching: .any)["mihbara-undo"].buttons["undo-button"]
        XCTAssertTrue(button.waitForExistence(timeout:8), app.debugDescription)
        XCTAssertTrue(button.isOnScreen(in: app), app.debugDescription)
        button.tapCentre()
    }
    private func shot(_ app: XCUIApplication, _ name: String) {
        let s = app.screenshot(), a = XCTAttachment(screenshot:s); a.name = name; a.lifetime = .keepAlways; add(a)
        // xcodebuild can hang after the run and lose attachments; a shot folder keeps them on disk.
        if let dir = ProcessInfo.processInfo.environment["MADAR_SHOT_DIR"] { try? s.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")) }
    }
    /// Short drags, so a longer room never carries the button past the top between two checks.
    private func reach(_ app: XCUIApplication, _ button: XCUIElement) {
        for _ in 0..<14 where !button.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        }
        XCTAssertTrue(button.isHittable)
    }
    func testSpotlightBookIndexIsVisibleOptInAndCanBeTurnedOff() {
        continueAfterFailure = false
        let storeID = UUID().uuidString
        var app = self.app("empty", storeID: storeID); app.launch()
        let customize = app.buttons["tab-customize"]; XCTAssertTrue(customize.waitForExistence(timeout: 20)); customize.tap()
        let search = app.textFields["settings-search"]; XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); search.typeText("فهرسة")
        var toggle = app.switches["setting-core.spotlightIndex"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertTrue(app.staticTexts["يفهرس عناوين كتب المحبرة فقط؛ لا يُفهرس نص الكتب أو المؤلفون أو الملاحظات الخاصة."].exists)
        search.typeText(XCUIKeyboardKey.return.rawValue)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), app.debugDescription)
        shot(app, "M7-spotlight-off-L")
        toggle.tap(); XCTAssertTrue(toggle.waitForValue("1", timeout: 8))
        app.terminate()
        app = self.app("empty", storeID: storeID); app.launch()
        let reopenedCustomize = app.buttons["tab-customize"]; XCTAssertTrue(reopenedCustomize.waitForExistence(timeout: 20)); reopenedCustomize.tap()
        let reopenedSearch = app.textFields["settings-search"]; XCTAssertTrue(reopenedSearch.waitForExistence(timeout: 10)); reopenedSearch.tap(); reopenedSearch.typeText("فهرسة")
        toggle = app.switches["setting-core.spotlightIndex"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(toggle.value as? String, "1", "The Spotlight choice must persist after relaunch.")
        reopenedSearch.typeText(XCUIKeyboardKey.return.rawValue)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), app.debugDescription)
        shot(app, "M7-spotlight-on-L")
        toggle.tap(); XCTAssertTrue(toggle.waitForValue("0", timeout: 8))
    }

    /// M6 audit: the library says how many books there are, tells each kind apart, and counts what a search matches.
    func testLibraryCountsBooksNamesTheOldShelfAndCountsMatches() {
        continueAfterFailure = false; let app = app("home"); app.launch(); open(app)
        let library = app.buttons["mihbara-library"]; reach(app, library); shot(app, "M6-shelf-covers-L"); library.tap()
        XCTAssertTrue(app.staticTexts["٣ كتب في مكتبتك."].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts["قديمًا"].exists, "an old-shelf book must not be labelled finished")
        XCTAssertTrue(app.staticTexts["كتاب ورقي، ١٨٠ صفحة"].exists)
        shot(app, "M6-audit-library-L")
        let search = app.textFields["mihbara-library-search"]; search.tap(); search.typeText("ينتظر")
        XCTAssertTrue(app.staticTexts["mihbara-library-status"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["mihbara-library-status"].label.hasPrefix("المطابق: كتاب واحد"), app.staticTexts["mihbara-library-status"].label)
    }
    /// A long press on a library row moves the book between shelves with the existing book.moveShelf command.
    func testLongPressMovesATableBookToFinished() {
        continueAfterFailure = false; let app = app("home"); app.launch(); open(app)
        let library = app.buttons["mihbara-library"]; reach(app, library); library.tap()
        let readingLabels = app.staticTexts.matching(NSPredicate(format: "label == %@", "أقرؤه"))
        XCTAssertTrue(readingLabels.firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        let before = readingLabels.count
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-library-book-")).containing(NSPredicate(format: "label == %@", "أقرؤه")).firstMatch
        row.press(forDuration: 1.2)
        let finish = app.buttons["أنهيته"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5), app.debugDescription); shot(app, "M6-audit-shelf-menu-L"); finish.tap()
        let fewer = XCTNSPredicateExpectation(predicate: NSPredicate(block: { _, _ in readingLabels.count == before - 1 }), object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [fewer], timeout: 8), .completed, "before \(before), after \(readingLabels.count)")
    }
    func testDeletingBookHidesItFromShelvesAndUndoRestoresIt() {
        continueAfterFailure = false; let app = app("home"); app.launch(); open(app)
        let library = app.buttons["mihbara-library"]; reach(app, library); library.tap()
        let book = app.staticTexts["رحلة القراءة"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "M6-J13-delete-before-L")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-library-book-")).containing(NSPredicate(format: "label CONTAINS %@", "رحلة القراءة")).firstMatch
        row.press(forDuration: 1.2)
        let remove = app.buttons["mihbara-book-delete"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5), app.debugDescription); remove.tap()
        XCTAssertTrue(app.textFields["mihbara-library-search"].waitForNonExistence(timeout: 8), "Dismiss the library before presenting the removal confirmation.")
        let confirm = app.buttons["احذف من مكتبتي"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        shot(app, "M6-J13-delete-confirm-L")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "يبقى عنوانه وسجل جلسات القراءة")).firstMatch.exists, app.debugDescription)
        confirm.tap()
        // FB-31 keeps the lobby alive behind the room; its tile refreshes when the lobby is shown again, so only the Mihbara is checked here.
        XCTAssertTrue(app.otherElements["settings-tab"].staticTexts["رحلة القراءة"].waitForNonExistence(timeout: 8), app.debugDescription)
        shot(app, "M6-J13-delete-after-L")
        undo(app)
        reach(app, library); library.tap()
        XCTAssertTrue(app.staticTexts["رحلة القراءة"].waitForExistence(timeout: 8), app.debugDescription)
    }
    func testLibraryRenameAndOpenWaitForTheLibrarySheetToDismiss() {
        continueAfterFailure = false; let app = app("home", fileRow: true); app.launch(); open(app)
        let library = app.buttons["mihbara-library"]; reach(app, library); library.tap()
        let readingBook = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-library-book-"))
            .containing(NSPredicate(format: "label CONTAINS %@", "ملف قابل للتعديل")).firstMatch
        XCTAssertTrue(readingBook.waitForExistence(timeout: 8), app.debugDescription)
        readingBook.press(forDuration: 1.2)
        let rename = app.buttons["mihbara-book-rename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5), app.debugDescription); rename.tap()
        XCTAssertTrue(app.textFields["mihbara-library-search"].waitForNonExistence(timeout: 8), "Dismiss the library before presenting rename.")
        XCTAssertTrue(app.textFields["عنوان الكتاب"].waitForExistence(timeout: 5), app.debugDescription)
        app.alerts.buttons["إلغاء"].tap()

        reach(app, library); library.tap()
        let wantBook = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-library-book-"))
            .containing(NSPredicate(format: "label CONTAINS %@", "كتاب ينتظر")).firstMatch
        XCTAssertTrue(wantBook.waitForExistence(timeout: 8), app.debugDescription); wantBook.tap()
        XCTAssertTrue(app.textFields["mihbara-library-search"].waitForNonExistence(timeout: 8), "Dismiss the library before opening book details.")
        XCTAssertTrue(app.buttons["mihbara-paper-start"].waitForExistence(timeout: 8), app.debugDescription)
    }
    func testEPUBNearEndShowsNativeProgressInsteadOfBorrowedPrintPages() {
        continueAfterFailure = false
        let app = app("home", fileNearEnd: true); app.launch(); open(app)
        let progress = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "تقدّمك ٩٩٪")).firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["أتممت قراءته"].exists, app.debugDescription)
        let percentages = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "٪"))
        XCTAssertTrue(percentages.firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(percentages.allElementsBoundByIndex.contains { $0.label.contains("٩٩") }, app.debugDescription)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "بقيت صفحة واحدة")).firstMatch.exists, app.debugDescription)
        let continueBook = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "mihbara-book-continue", "أكمل القراءة")).firstMatch
        XCTAssertTrue(continueBook.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "M15-epub-native-progress-L")
        let library = app.buttons["mihbara-library"]
        // The Mihbara is a full-screen cover, so the room bar is usually not on screen; then the screen's edge is the limit.
        let bottomBar = app.descendants(matching: .any)["fixed-tab-bar"].firstMatch
        let clearOfBottomBar = (bottomBar.exists ? bottomBar.frame.minY : app.frame.maxY) - 16
        for _ in 0..<5 where library.frame.maxY > clearOfBottomBar { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(library.isHittable, app.debugDescription)
        XCTAssertLessThan(library.frame.maxY, clearOfBottomBar, app.debugDescription)
        library.tap()
        XCTAssertTrue(app.textFields["mihbara-library-search"].waitForExistence(timeout: 8), app.debugDescription)
        let file = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "mihbara-library-book-", "ملف قابل للتعديل")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 8), app.debugDescription)
        let fileLabel = file.label.unicodeScalars.filter { ![0x200E, 0x200F, 0x2066, 0x2067, 0x2068, 0x2069].contains($0.value) }.map(String.init).joined()
        XCTAssertTrue(fileLabel.contains("٩٩٪"), fileLabel)
        XCTAssertFalse(fileLabel.contains("١٠٠٪"), fileLabel)
        shot(app, "AU-87-file-near-end-library-L")
        app.terminate()
    }
    func testEmptyShelfPaperAddAndUndo() {
        continueAfterFailure = false; let app = app("empty"); app.launch(); open(app); shot(app,"M6-V01-empty-L")
        app.buttons["mihbara-add-paper"].tap()
        let paperSource = app.descendants(matching: .any)["mihbara-add-source-paper"]
        XCTAssertTrue(paperSource.waitForExistence(timeout:5)); paperSource.tap()
        let title = app.textFields["mihbara-paper-title"]; XCTAssertTrue(title.waitForExistence(timeout:8)); title.tap(); title.typeText("كتابي الأول")
        let author = app.textFields["mihbara-paper-author"]; author.tap(); author.typeText("من مكتبتي")
        let pages = app.textFields["mihbara-paper-pages"]; pages.tap(); pages.typeText("٢٥٠"); if app.toolbars.buttons["تمّ"].exists { app.toolbars.buttons["تمّ"].tap() }
        let save = app.buttons["mihbara-paper-save"]; reach(app,save); shot(app,"M6-V01-add-paper-L"); save.tap()
        XCTAssertTrue(app.staticTexts["كتابي الأول"].firstMatch.waitForExistence(timeout:8)); shot(app, "M6-shared-added-L")
        XCTAssertFalse(app.descendants(matching: .any)["undo-button"].waitForExistence(timeout: 2), "FB-32: undo is offered only after a deletion.")
    }
    func testPaperIndexUsesEditableChapterRowsAndOneUndoableSave() {
        continueAfterFailure = false; let app = app("empty", paperIndex: true); app.launch(); open(app)
        app.buttons["mihbara-add-paper"].tap()
        app.descendants(matching: .any)["mihbara-add-source-paper"].tap()
        let title = app.textFields["mihbara-paper-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(title.value as? String, "دفتر البدايات")
        XCTAssertEqual(app.textFields["mihbara-paper-chapter-title-0"].value as? String, "مدخل إلى القراءة")
        shot(app, "M6-V20-paper-index-L")
        let scroll = app.scrollViews.firstMatch
        scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82))
            .press(forDuration: 0.33, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.79)))
        shot(app, "M6-V20-paper-index-s1-L")
        let save = app.buttons["mihbara-paper-save"]; reach(app, save); save.tap()
        XCTAssertTrue(app.staticTexts["دفتر البدايات"].waitForExistence(timeout: 8))
        noUndo(app)
    }
    /// Owner 29 Nov (whole-app pass): rows used to follow their position, so deleting a chapter could leave the last row
    /// reading past the end of the list. Deleting one keeps the editor and moves the later chapters up in order.
    func testDeletingAChapterKeepsTheEditorAndTheOrder() {
        continueAfterFailure = false; let app = app("empty", paperIndex: true); app.launch(); open(app)
        app.buttons["mihbara-add-paper"].tap()
        app.descendants(matching: .any)["mihbara-add-source-paper"].tap()
        XCTAssertTrue(app.textFields["mihbara-paper-chapter-title-1"].waitForExistence(timeout: 8), app.debugDescription)
        let source = app.buttons["mihbara-paper-page-source-1"]; reach(app, source); source.tap()
        let delete = app.buttons["احذف الفصل"]; XCTAssertTrue(delete.waitForExistence(timeout: 5), app.debugDescription); delete.tap()
        XCTAssertEqual(app.textFields["mihbara-paper-chapter-title-1"].value as? String, "أدوات للتأمل", app.debugDescription)
        XCTAssertEqual(app.textFields["mihbara-paper-chapter-title-4"].value as? String, "خاتمة الدفتر", app.debugDescription)
        XCTAssertFalse(app.textFields["mihbara-paper-chapter-title-5"].exists, app.debugDescription)
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testPaperIndexBackConfirmsBeforeDiscardingChanges() throws {
        continueAfterFailure = false
        let app = app("empty", paperIndex: true); app.launch(); open(app)
        app.buttons["mihbara-add-paper"].tap()
        app.descendants(matching: .any)["mihbara-add-source-paper"].tap()
        let chapter = app.textFields["mihbara-paper-chapter-title-0"]
        XCTAssertTrue(chapter.waitForExistence(timeout: 8), app.debugDescription)
        let original = try XCTUnwrap(chapter.value as? String)
        chapter.tap(); chapter.typeText(" تعديل مؤقت")
        let changed = try XCTUnwrap(chapter.value as? String)
        if app.toolbars.buttons["تمّ"].exists { app.toolbars.buttons["تمّ"].tap() }
        let back = app.buttons["mihbara-paper-back"]
        for _ in 0..<8 where !back.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(back.isHittable, app.debugDescription); back.tap()
        // iOS 27 shows this confirmation as a popover with no cancel row; tapping outside it keeps writing.
        let keep = app.otherElements["PopoverDismissRegion"]
        XCTAssertTrue(keep.waitForExistence(timeout: 8), app.debugDescription); keep.tap()
        XCTAssertEqual(chapter.value as? String, changed, "Keeping the editor open preserves the draft.")
        back.tap()
        let discard = app.buttons["mihbara-paper-discard"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 8), app.debugDescription); discard.tap()
        XCTAssertTrue(app.buttons["mihbara-add-source-paper"].waitForExistence(timeout: 8), app.debugDescription)

        app.buttons["mihbara-add-source-paper"].tap()
        let reopened = app.textFields["mihbara-paper-chapter-title-0"]
        XCTAssertTrue(reopened.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(reopened.value as? String, original, "Discard leaves the book's saved index unchanged.")
        let close = app.buttons["mihbara-paper-back"]
        for _ in 0..<8 where !close.isHittable { app.swipeDown(velocity: .slow) }
        close.tap()
    }
    func testBlankPaperIndexClosesWithoutDiscardPrompt() {
        continueAfterFailure = false
        let app = app("empty"); app.launch(); open(app)
        app.buttons["mihbara-add-paper"].tap()
        let source = app.descendants(matching: .any)["mihbara-add-source-paper"]
        XCTAssertTrue(source.waitForExistence(timeout: 8), app.debugDescription); source.tap()
        let back = app.buttons["mihbara-paper-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 8), app.debugDescription)
        back.tap()
        XCTAssertTrue(source.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.buttons["mihbara-paper-discard"].exists, "An untouched form should close directly.")
    }
    func testPaperBookCardOpensPrefilledIndexEditorAndUndoRestoresMissingIndex() {
        continueAfterFailure = false; let app = app("empty"); app.launch(); open(app)
        app.buttons["mihbara-add-paper"].tap()
        app.descendants(matching: .any)["mihbara-add-source-paper"].tap()
        let title = app.textFields["mihbara-paper-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8), app.debugDescription)
        reach(app, title)
        title.tap(); title.typeText("كتاب ورقي تجريبي")
        let author = app.textFields["mihbara-paper-author"]; author.tap(); author.typeText("من مكتبتي")
        let pages = app.textFields["mihbara-paper-pages"]; pages.tap(); pages.typeText("١٢٠")
        app.buttons["mihbara-paper-shelf"].tap()
        let wantShelf = app.buttons["أبي أقرأه"]
        XCTAssertTrue(wantShelf.waitForExistence(timeout: 5), app.debugDescription)
        wantShelf.tap()
        if app.toolbars.buttons["تمّ"].exists { app.toolbars.buttons["تمّ"].tap() }
        let saveBook = app.buttons["mihbara-paper-save"]; reach(app, saveBook); saveBook.tap()

        let homeScroll = app.scrollViews.firstMatch
        XCTAssertTrue(homeScroll.waitForExistence(timeout: 8), app.debugDescription)
        for _ in 0..<6 { homeScroll.swipeDown(velocity: .slow) }
        let wantShelfTab = app.buttons["mihbara-shelf-want"]
        XCTAssertTrue(wantShelfTab.isOnScreen(in: app), app.debugDescription)
        wantShelfTab.tapCentre()
        let book = app.otherElements["mihbara-wall-want"].buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-book-")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); book.tap()
        let prompt = app.buttons["mihbara-paper-index-prompt"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts["صوّر فهرس طبعتك أو أضف عناوينه وصفحاته يدويًا"].exists)
        shot(app, "M6-V23-index-guidance-L")
        XCTAssertTrue(app.buttons["mihbara-paper-start"].exists)
        XCTAssertTrue(app.buttons["mihbara-paper-index-details"].exists)
        app.buttons["mihbara-paper-index-details"].tap()
        let savedPosition = app.textFields["mihbara-paper-position"]
        XCTAssertTrue(savedPosition.waitForExistence(timeout: 8), app.debugDescription)
        reach(app, savedPosition); savedPosition.tap(); savedPosition.press(forDuration: 1.1)
        if app.menuItems["تحديد الكل"].waitForExistence(timeout: 2) { app.menuItems["تحديد الكل"].tap() }
        else { savedPosition.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8)) }
        savedPosition.typeText("٤٧")
        if app.toolbars.buttons["تمّ"].exists { app.toolbars.buttons["تمّ"].tap() }
        let savePosition = app.buttons["mihbara-paper-save"]; reach(app, savePosition); savePosition.tap()
        XCTAssertTrue(app.buttons["mihbara-paper-index-prompt"].waitForExistence(timeout: 8), app.debugDescription)
        let positionSummary = app.staticTexts["mihbara-paper-position-summary"]
        XCTAssertTrue(positionSummary.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(positionSummary.label.contains("٤٧"), positionSummary.label)
        XCTAssertTrue(app.buttons["mihbara-paper-start"].label.contains("واصل القراءة"))
        shot(app, "M6-V23-page-progress-after-L")
        app.buttons["mihbara-paper-start"].tap()
        let continueBook = app.buttons["mihbara-book-continue"]
        reach(app, continueBook); continueBook.tap()
        shot(app, "M6-V23-paper-card-s1-L")

        app.buttons["mihbara-paper-index-details"].tap()
        let chapter = app.textFields["mihbara-paper-chapter-title-0"]
        XCTAssertTrue(chapter.waitForExistence(timeout: 8), app.debugDescription)
        chapter.tap(); chapter.typeText("بداية الطريق")
        if app.toolbars.buttons["تمّ"].exists { app.toolbars.buttons["تمّ"].tap() }
        let saveIndex = app.buttons["mihbara-paper-save"]; reach(app, saveIndex); saveIndex.tap()
        XCTAssertTrue(app.staticTexts["فهرس طبعتك"].waitForExistence(timeout: 8), app.debugDescription)
        app.buttons["mihbara-paper-start"].tap()
        noUndo(app)

        let savedBook = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(savedBook.waitForExistence(timeout: 8), app.debugDescription); savedBook.tap()
        // FB-32: no undo after a save, so the index typed above is kept and shows on the reopened card.
        XCTAssertTrue(app.staticTexts["فهرس طبعتك"].waitForExistence(timeout: 8), app.debugDescription)
    }

    func testLongPaperTitleKeepsReadingAndDetailsActionsReachable() {
        continueAfterFailure = false; let app = app("empty"); app.launch(); open(app)
        app.buttons["mihbara-add-paper"].tap()
        app.descendants(matching: .any)["mihbara-add-source-paper"].tap()
        let titleText = "مدخل طويل إلى القراءة العربية وفنون المطالعة في مجالس العلم وما وراءها"
        let title = app.textFields["mihbara-paper-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8), app.debugDescription)
        title.tap(); title.typeText(titleText)
        let author = app.textFields["mihbara-paper-author"]; author.tap(); author.typeText("من مكتبتي")
        let pages = app.textFields["mihbara-paper-pages"]; pages.tap(); pages.typeText("١٢٠")
        app.buttons["mihbara-paper-shelf"].tap()
        let wantShelf = app.buttons["أبي أقرأه"]
        XCTAssertTrue(wantShelf.waitForExistence(timeout: 5), app.debugDescription); wantShelf.tap()
        if app.toolbars.buttons["تمّ"].exists { app.toolbars.buttons["تمّ"].tap() }
        let save = app.buttons["mihbara-paper-save"]; reach(app, save); save.tap()

        let homeScroll = app.scrollViews.firstMatch
        XCTAssertTrue(homeScroll.waitForExistence(timeout: 8), app.debugDescription)
        for _ in 0..<6 { homeScroll.swipeDown(velocity: .slow) }
        let wantShelfTab = app.buttons["mihbara-shelf-want"]
        XCTAssertTrue(wantShelfTab.isOnScreen(in: app), app.debugDescription); wantShelfTab.tapCentre()
        let book = app.otherElements["mihbara-wall-want"].buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "mihbara-book-")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); book.tap()

        let details = app.buttons["mihbara-paper-index-details"]
        let start = app.buttons["mihbara-paper-start"]
        XCTAssertTrue(details.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(details.isHittable, app.debugDescription)
        XCTAssertTrue(start.isHittable, app.debugDescription)
        details.tap()
        let position = app.textFields["mihbara-paper-position"]
        XCTAssertTrue(position.waitForExistence(timeout: 8), app.debugDescription)
        position.tap(); position.press(forDuration: 1.1)
        if app.menuItems["تحديد الكل"].waitForExistence(timeout: 2) { app.menuItems["تحديد الكل"].tap() }
        else { position.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8)) }
        position.typeText("٤٧")
        if app.toolbars.buttons["تمّ"].exists { app.toolbars.buttons["تمّ"].tap() }
        let savePosition = app.buttons["mihbara-paper-save"]; reach(app, savePosition); savePosition.tap()

        XCTAssertTrue(app.staticTexts["mihbara-paper-position-summary"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-paper-start"].label.contains("واصل القراءة"))
        XCTAssertFalse(app.staticTexts["mihbara-paper-title-pinned"].exists, app.debugDescription)
        shot(app, "M6-V23-long-title-actions-L")
        // FB-34/36: the card (cover, title, place, two actions) fits without scrolling, so its title never needs pinning; after a swipe
        // the full title and both actions are still in view. The pinned line stays for a card that does scroll.
        app.swipeUp(velocity: .slow)
        let fullTitle = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "مدخل طويل إلى القراءة")).firstMatch
        XCTAssertTrue(fullTitle.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(fullTitle.isHittable || app.staticTexts["mihbara-paper-title-pinned"].isHittable, app.debugDescription)
        XCTAssertTrue(details.isHittable, app.debugDescription)
        XCTAssertTrue(start.isHittable, app.debugDescription)
        shot(app, "M6-V23-long-title-actions-s1-L")
        details.tap()
        XCTAssertTrue(app.textFields["mihbara-paper-position"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(String(describing: app.textFields["mihbara-paper-position"].value).contains("٤٧"))
    }

    func testAddBookSourcesShowsV1FormatsAndHonestEmptyState() {
        continueAfterFailure = false; let app = app("home"); app.launch(); open(app)
        let addBook = app.buttons["mihbara-add-paper"]
        XCTAssertTrue(addBook.label.contains("أضف كتابًا"))
        addBook.tap()
        XCTAssertTrue(app.staticTexts["أضف كتابًا"].waitForExistence(timeout:8), app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-add-source-file"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-add-source-paper"].exists)
        XCTAssertTrue(app.buttons["mihbara-add-source-goodreads"].exists)
        XCTAssertTrue(app.staticTexts["PDF مصوّر"].exists)
        XCTAssertTrue(app.staticTexts["لا يوجد ملف وصل مؤخرًا"].exists)
        XCTAssertFalse(app.staticTexts["تصدير الشاملة"].exists)
        shot(app, "M6-V16-add-L")
        app.descendants(matching: .any)["mihbara-add-source-paper"].tap()
        XCTAssertTrue(app.textFields["mihbara-paper-title"].waitForExistence(timeout:8), app.debugDescription)
    }
    func testLocalEPUBOpensInArabicReaderAndClosesBackToItsShelf() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL)); app.launch(); open(app)
        // The book being read sits open on the desk (owner, 21 Oct), not on the shelf.
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        XCTAssertTrue(app.buttons["mihbara-reader-close"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.staticTexts["كتاب اختبار القارئ"].exists)
        XCTAssertTrue(app.staticTexts["تأمل في القراءة"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "القراءة باب يدخل")).firstMatch.waitForExistence(timeout: 12), app.debugDescription)
        let printPage = app.staticTexts["mihbara-reader-print-page"]
        XCTAssertTrue(printPage.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(printPage.label.contains("بحسب الملف"), printPage.label)
        XCTAssertTrue(printPage.label.contains("٤٥٣"), printPage.label)
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-reader-progress"].exists)
        XCTAssertTrue(app.buttons["mihbara-reader-settings"].exists)
        XCTAssertTrue(app.buttons["mihbara-reader-contents"].exists)
        XCTAssertTrue(app.buttons["mihbara-reader-listen"].exists)
        shot(app, "M6-V06-reader-L")
        app.buttons["mihbara-reader-settings"].tap()
        let defaultSize = app.buttons["mihbara-reader-size-4"]
        XCTAssertTrue(defaultSize.waitForExistence(timeout: 5))
        XCTAssertTrue(defaultSize.isSelected)
        app.buttons["mihbara-reader-size-5"].tap()
        XCTAssertTrue(app.buttons["mihbara-reader-font-amiri"].isSelected)
        app.buttons["mihbara-reader-font-thmanyahSans"].tap()
        XCTAssertTrue(app.buttons["mihbara-reader-font-thmanyahSans"].waitForSelection(timeout: 5))
        shot(app, "M6-V07-font-sheet-L")
        XCTAssertTrue(app.buttons["mihbara-reader-settings-close"].isHittable)
        app.buttons["mihbara-reader-settings-close"].tap()
        sleep(2); shot(app, "M6-V07-font-sans-L")
        app.buttons["mihbara-reader-settings"].tap()
        XCTAssertTrue(app.buttons["mihbara-reader-font-thmanyahSans"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["mihbara-reader-font-thmanyahSans"].isSelected)
        app.buttons["mihbara-reader-font-thmanyahSerif"].tap()
        XCTAssertTrue(app.buttons["mihbara-reader-font-thmanyahSerif"].waitForSelection(timeout: 5))
        app.buttons["mihbara-reader-settings-close"].tap()
        sleep(2); shot(app, "M6-V07-font-serif-L")
        // Page options: change each, undo the last, then reset to the agreed defaults.
        app.buttons["mihbara-reader-settings"].tap()
        let more = app.buttons["mihbara-reader-more"]; XCTAssertTrue(more.waitForExistence(timeout: 5)); more.tap()
        let footerBar = app.buttons["mihbara-reader-footer-bar"]
        for _ in 0..<4 where !footerBar.isHittable { app.swipeUp(velocity: .slow) }
        app.buttons["mihbara-reader-lineSpacing-3"].tap()
        XCTAssertTrue(app.buttons["mihbara-reader-lineSpacing-3"].waitForSelection(timeout: 5))
        app.buttons["mihbara-reader-margins-1"].tap()
        XCTAssertTrue(app.buttons["mihbara-reader-margins-1"].waitForSelection(timeout: 5))
        let justify = app.switches["mihbara-reader-justify"], heavier = app.switches["mihbara-reader-heavier"]
        XCTAssertEqual(justify.value as? String, "1"); XCTAssertEqual(heavier.value as? String, "0")
        heavier.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5)).tap()
        XCTAssertTrue(heavier.waitForValue("1", timeout: 5))
        footerBar.tap()
        XCTAssertTrue(footerBar.waitForSelection(timeout: 5))
        shot(app, "M6-V07-options-changed-L")
        // FB-32: a reader option is changed back by choosing it again; no undo bar.
        XCTAssertFalse(app.descendants(matching: .any)["undo-button"].waitForExistence(timeout: 2), "FB-32: undo is offered only after a deletion.")
        app.buttons["mihbara-reader-footer-full"].tap()
        XCTAssertTrue(app.buttons["mihbara-reader-footer-full"].waitForSelection(timeout: 5))
        XCTAssertTrue(app.buttons["mihbara-reader-lineSpacing-3"].isSelected)
        footerBar.tap(); XCTAssertTrue(footerBar.waitForSelection(timeout: 5))
        app.buttons["mihbara-reader-settings-close"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-reader-progress"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["mihbara-reader-print-page"].exists)
        sleep(2); shot(app, "M6-V07-options-reader-L")
        app.buttons["mihbara-reader-settings"].tap()
        if !app.buttons["mihbara-reader-reset"].exists { app.buttons["mihbara-reader-more"].tap() }
        let reset = app.buttons["mihbara-reader-reset"]
        for _ in 0..<4 where !reset.isHittable { app.swipeUp(velocity: .slow) }
        reset.tap()
        XCTAssertTrue(app.buttons["mihbara-reader-footer-full"].waitForSelection(timeout: 5))
        XCTAssertTrue(app.buttons["mihbara-reader-lineSpacing-2"].isSelected)
        XCTAssertTrue(app.buttons["mihbara-reader-margins-2"].isSelected)
        XCTAssertEqual(app.switches["mihbara-reader-heavier"].value as? String, "0")
        for _ in 0..<4 { app.swipeDown(velocity: .slow); if app.buttons["mihbara-reader-size-4"].isHittable { break } }
        XCTAssertTrue(app.buttons["mihbara-reader-size-4"].isSelected)
        XCTAssertTrue(app.buttons["mihbara-reader-font-amiri"].isSelected)
        shot(app, "M6-V07-sheet-L")
        app.buttons["mihbara-reader-settings-close"].tap()
        XCTAssertTrue(app.staticTexts["mihbara-reader-print-page"].waitForExistence(timeout: 5))
        app.buttons["mihbara-reader-contents"].tap()
        XCTAssertTrue(app.staticTexts["فهرس الكتاب"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["mihbara-reader-contents-close"].isHittable)
        app.buttons["mihbara-reader-contents-close"].tap()
        app.buttons["mihbara-reader-close"].tap()
        XCTAssertTrue(app.buttons["mihbara-add-paper"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-book-continue"].waitForExistence(timeout: 8))
    }

    func testEPUBCloseOffersRetryForAQueuedLocatorSave() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL), readingLocatorFailureOnClose: true)
        app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        let close = app.buttons["mihbara-reader-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 20), app.debugDescription)
        close.tap()
        let pendingSave = app.alerts["القارئ"]
        XCTAssertTrue(pendingSave.waitForExistence(timeout: 10), app.debugDescription)
        shot(app, "AU96-Mihbara-EPUB-save-retry-close-L")
        let retry = pendingSave.buttons["mihbara-reading-save-retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 3), app.debugDescription)
        retry.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription)
    }

    func testOpeningOriginalPDFWaitsForEPUBPositionRetry() {
        continueAfterFailure = false
        let pdf = fixturePDF(pageTexts: ["هذه بداية الكتاب.", "هذه خاتمة الكتاب."])
        let app = app("reader", pdf: pdf, readingLocatorFailureOnClose: true)
        app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        let contents = app.buttons["mihbara-reader-contents"]
        XCTAssertTrue(contents.waitForExistence(timeout: 20), app.debugDescription); contents.tap()
        let firstPage = app.buttons["mihbara-reader-toc-1"]
        XCTAssertTrue(firstPage.waitForExistence(timeout: 8), app.debugDescription); firstPage.tap()
        let printedPage = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "mihbara-reader-print-page", "ص ١")).firstMatch
        XCTAssertTrue(printedPage.waitForExistence(timeout: 12), app.debugDescription)
        let original = app.buttons["mihbara-reader-original-pdf"]
        XCTAssertTrue(original.isHittable, app.debugDescription); original.tap()

        let pendingSave = app.alerts["القارئ"]
        XCTAssertTrue(pendingSave.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-reader-close"].exists)
        let pdfClose = app.buttons["mihbara-pdf-close"]
        XCTAssertFalse(pdfClose.exists)
        let retry = pendingSave.buttons["mihbara-reading-save-retry"].firstMatch
        XCTAssertTrue(retry.exists); retry.tap()
        XCTAssertTrue(pdfClose.waitForExistence(timeout: 15), app.debugDescription)
        let visiblePage = "صفحة الملف \u{2068}١\u{2069} من \u{2068}٢\u{2069}"
        let page = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label == %@", "mihbara-pdf-page", visiblePage)).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 8), app.debugDescription)
    }

    func testEPUBReadingSaveErrorCanRetryWithoutLeavingTheReader() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL), readingLocatorFailures: 1)
        app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        let close = app.buttons["mihbara-reader-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 20), app.debugDescription)
        let writeError = app.alerts["لم تكتمل العملية"]
        XCTAssertTrue(writeError.waitForExistence(timeout: 12), app.debugDescription)
        let retry = writeError.buttons["mihbara-reading-save-retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 3), app.debugDescription)
        shot(app, "AU96-Mihbara-EPUB-save-retry-immediate-L")
        retry.tap()
        XCTAssertTrue(writeError.waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(close.isHittable, app.debugDescription)
        close.tap()
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription)
    }

    func testEPUBSessionSaveFailureKeepsReaderOpenForRetry() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL), readingSessionSaveFailureOnce: true)
        app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        let close = app.buttons["mihbara-reader-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 20), app.debugDescription)
        shot(app, "AU96-Mihbara-session-save-idle-L")
        Thread.sleep(forTimeInterval: 65)
        close.tap()
        let pendingSave = app.alerts["القارئ"]
        XCTAssertTrue(pendingSave.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(pendingSave.buttons["mihbara-reading-save-retry"].firstMatch.waitForExistence(timeout: 3), app.debugDescription)
        shot(app, "AU96-Mihbara-session-save-failure-L")
        pendingSave.buttons["mihbara-reading-save-retry"].firstMatch.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription)
    }

    func testPDFCloseOffersRetryForAQueuedLocatorSave() {
        continueAfterFailure = false
        let app = app("missingFile", pdf: fixturePDF(), readingLocatorFailureOnClose: true)
        app.launchEnvironment["MADAR_UI_MIHBARA_PDF_READY"] = "1"
        app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        let close = app.buttons["mihbara-pdf-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 15), app.debugDescription)
        close.tap()
        let pendingSave = app.alerts["قارئ PDF"]
        XCTAssertTrue(pendingSave.waitForExistence(timeout: 10), app.debugDescription)
        let retry = pendingSave.buttons["mihbara-reading-save-retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 3), app.debugDescription)
        shot(app, "AU96-Mihbara-PDF-save-retry-L")
        retry.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription)
    }

    func testArabicExpandedReaderSettingsPersistAcrossRelaunchAndUndoReset() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let epub = try Data(contentsOf: fixtureURL)
        let storeID = UUID().uuidString
        let app = app("reader", epub: epub, storeID: storeID)
        app.launch(); open(app)
        var book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        XCTAssertTrue(app.buttons["mihbara-reader-settings"].waitForExistence(timeout: 20), app.debugDescription)
        app.buttons["mihbara-reader-settings"].tap()
        let more = app.buttons["mihbara-reader-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), app.debugDescription); more.tap()

        let lineSpacing = app.buttons["mihbara-reader-lineSpacing-3"]
        reach(app, lineSpacing); lineSpacing.tap()
        XCTAssertTrue(lineSpacing.waitForSelection(timeout: 8), app.debugDescription)
        let margins = app.buttons["mihbara-reader-margins-1"]
        reach(app, margins); margins.tap()
        XCTAssertTrue(margins.waitForSelection(timeout: 8), app.debugDescription)
        let justify = app.switches["mihbara-reader-justify"]
        XCTAssertEqual(justify.value as? String, "1", app.debugDescription); justify.tap()
        XCTAssertTrue(justify.waitForValue("0", timeout: 8), app.debugDescription)
        let heavier = app.switches["mihbara-reader-heavier"]
        XCTAssertEqual(heavier.value as? String, "0", app.debugDescription); heavier.tap()
        XCTAssertTrue(heavier.waitForValue("1", timeout: 8), app.debugDescription)
        let footerBar = app.buttons["mihbara-reader-footer-bar"]
        reach(app, footerBar); footerBar.tap()
        XCTAssertTrue(footerBar.waitForSelection(timeout: 8), app.debugDescription)
        app.buttons["mihbara-reader-settings-close"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-reader-progress"].waitForExistence(timeout: 8), app.debugDescription)

        app.terminate(); app.launch(); open(app)
        book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        XCTAssertTrue(app.buttons["mihbara-reader-settings"].waitForExistence(timeout: 20), app.debugDescription)
        app.buttons["mihbara-reader-settings"].tap()
        let reopenedMore = app.buttons["mihbara-reader-more"]
        XCTAssertTrue(reopenedMore.waitForExistence(timeout: 5), app.debugDescription); reopenedMore.tap()
        shot(app, "M6-V24-reader-settings-reopened-L")
        let reopenedSpacing = app.buttons["mihbara-reader-lineSpacing-3"]
        reach(app, reopenedSpacing); XCTAssertTrue(reopenedSpacing.isSelected, app.debugDescription)
        let reopenedMargins = app.buttons["mihbara-reader-margins-1"]
        reach(app, reopenedMargins); XCTAssertTrue(reopenedMargins.isSelected, app.debugDescription)
        XCTAssertEqual(app.switches["mihbara-reader-justify"].value as? String, "0", app.debugDescription)
        XCTAssertEqual(app.switches["mihbara-reader-heavier"].value as? String, "1", app.debugDescription)
        let reopenedFooterBar = app.buttons["mihbara-reader-footer-bar"]
        reach(app, reopenedFooterBar); XCTAssertTrue(reopenedFooterBar.isSelected, app.debugDescription)
        shot(app, "M6-V24-reader-settings-reopened-s1-L")

        let reset = app.buttons["mihbara-reader-reset"]
        reach(app, reset); reset.tap()
        XCTAssertTrue(app.buttons["mihbara-reader-lineSpacing-2"].waitForSelection(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-reader-margins-2"].isSelected, app.debugDescription)
        XCTAssertTrue(app.switches["mihbara-reader-justify"].waitForValue("1", timeout: 8), app.debugDescription)
        XCTAssertTrue(app.switches["mihbara-reader-heavier"].waitForValue("0", timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-reader-footer-full"].waitForSelection(timeout: 8), app.debugDescription)
        shot(app, "M6-V24-reader-settings-reset-L")
        // Decision 22 Nov 2026: returning every reader setting to the agreed defaults is undoable, like a removal.
        XCTAssertTrue(app.descendants(matching: .any)["undo-button"].waitForExistence(timeout: 5), "A reset to the agreed defaults offers undo.")
    }

    func testReaderWordCardHighlightsParagraphUndoesNotesAndCopies() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL)); app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        useReaderMode(app, "scroll")
        var paragraph = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "القراءة باب يدخل")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 20), app.debugDescription)
        sleep(1)
        let closeReader = app.buttons["mihbara-reader-close"]
        let readerFooter = app.descendants(matching: .any)["mihbara-reader-print-page"]
        XCTAssertTrue(closeReader.exists, app.debugDescription)
        // A long press selects a word; Madar's card replaces the system menu.
        paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.15)).press(forDuration: 1.2)
        let card = app.descendants(matching: .any)["mihbara-word-card"]
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(closeReader.exists, "The word card should have a clear page without reader chrome.\n\(app.debugDescription)")
        XCTAssertFalse(readerFooter.exists, "The reader footer should leave room to read behind the word card.\n\(app.debugDescription)")
        // The device dictionary is offered only when it has the word; otherwise the card says nothing negative.
        XCTAssertFalse(app.staticTexts["لا يوجد تعريف لهذه الكلمة في قاموس الجهاز"].exists, app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-word-note"].exists)
        XCTAssertTrue(app.buttons["mihbara-word-copy"].exists)
        XCTAssertFalse(app.buttons["mihbara-highlight-yellow"].isSelected)
        shot(app, "M6-V08-card-L")
        app.swipeUp(velocity: .slow)
        sleep(1); shot(app, "M6-V08-card-s1-L")
        XCTAssertTrue(card.exists, app.debugDescription)
        app.buttons["mihbara-word-close"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout:5))
        XCTAssertTrue(closeReader.waitForExistence(timeout:5), app.debugDescription)
        useReaderMode(app, "pages")
        sleep(2)
        // Pages lay the chapter out again; press the copy of the paragraph that is on screen, not one in another column.
        let screen = app.windows.firstMatch.frame
        let copies = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "القراءة باب يدخل")).allElementsBoundByIndex
        paragraph = copies.first { screen.contains($0.frame) } ?? copies.first { screen.intersects($0.frame) } ?? paragraph
        paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.15)).press(forDuration: 1.2)
        XCTAssertTrue(card.waitForExistence(timeout:8), app.debugDescription)
        app.buttons["mihbara-highlight-yellow"].tap()
        XCTAssertTrue(app.buttons["mihbara-highlight-yellow"].waitForSelection(timeout: 8), app.debugDescription)
        let quoteCard = app.buttons["mihbara-quote-card-open"]
        XCTAssertTrue(quoteCard.waitForExistence(timeout: 5), app.debugDescription)
        quoteCard.tap()
        let quotePreview = app.descendants(matching: .any)["mihbara-quote-card-preview"]
        XCTAssertTrue(quotePreview.waitForExistence(timeout: 8), app.debugDescription)
        let quotedSentence = "القراءة باب يدخل منه الإنسان إلى خبرات من سبقه"
        XCTAssertEqual(quotePreview.label.components(separatedBy: quotedSentence).count - 1, 1, quotePreview.label)
        // OR-29: the quote alone by default; every extra is the reader's to add and remove.
        XCTAssertFalse(quotePreview.label.contains("كتاب اختبار القارئ"), quotePreview.label)
        XCTAssertFalse(quotePreview.label.contains("من مكتبتك"), quotePreview.label)
        shot(app, "M6-V08-quote-card-L")
        let quoteText = app.textViews["mihbara-quote-card-text"]
        XCTAssertTrue(quoteText.waitForExistence(timeout: 5), app.debugDescription)
        quoteText.tap()
        quoteText.typeText(" تجربة")
        XCTAssertTrue(app.buttons["mihbara-quote-card-restore"].waitForExistence(timeout: 5), app.debugDescription)
        let edited = NSPredicate(format: "label CONTAINS %@", "تجربة")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: edited, object: quotePreview)], timeout: 5), .completed, quotePreview.label)
        if app.buttons["mihbara-quote-card-done"].exists { app.buttons["mihbara-quote-card-done"].tap() }
        app.buttons["mihbara-quote-card-restore"].tap()
        XCTAssertFalse(quotePreview.label.contains("تجربة"), quotePreview.label)
        for extra in ["book", "source", "signature"] {
            let chip = app.buttons["mihbara-quote-extra-\(extra)"]
            if !chip.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(chip.waitForExistence(timeout: 5), app.debugDescription); chip.tap()
        }
        XCTAssertTrue(quotePreview.label.contains("كتاب اختبار القارئ"), quotePreview.label)
        XCTAssertTrue(quotePreview.label.contains("من مكتبتك"), quotePreview.label)
        XCTAssertTrue(quotePreview.label.contains("مِحبرة مدار"), quotePreview.label)
        XCTAssertFalse(quotePreview.label.contains("shamela.ws"), quotePreview.label)
        shot(app, "M6-V08-quote-card-extras-L")
        app.buttons["mihbara-quote-extra-book"].tap()
        XCTAssertFalse(quotePreview.label.contains("كتاب اختبار القارئ"), quotePreview.label)
        app.buttons["mihbara-quote-card-close"].tap()
        XCTAssertTrue(quoteCard.waitForExistence(timeout: 5), app.debugDescription)
        sleep(1); shot(app, "M6-V08-highlight-L")
        app.buttons["mihbara-highlight-green"].tap()
        XCTAssertTrue(app.buttons["mihbara-highlight-green"].waitForSelection(timeout: 8))
        XCTAssertFalse(app.buttons["mihbara-highlight-yellow"].isSelected)
        app.buttons["mihbara-word-close"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        XCTAssertTrue(closeReader.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(readerFooter.waitForExistence(timeout: 5), app.debugDescription)
        // Owner, 5 Nov 2026: undo only after a deletion, so a colour change shows none.
        XCTAssertFalse(app.descendants(matching: .any)["mihbara-reader-toast"].buttons["undo-button"].exists, app.debugDescription)
        // Tapping the highlighted paragraph reopens its card with its colour.
        paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        sleep(1); shot(app, "M6-V08-retap-L")
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-highlight-green"].waitForSelection(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["mihbara-word-lookup"].exists)
        let copiedButton = app.buttons["mihbara-word-copy"]
        copiedButton.tap()
        XCTAssertTrue(copiedButton.waitForLabel("نُسخت", timeout: 2), app.debugDescription)
        app.buttons["mihbara-word-note"].tap()
        let text = app.textViews["mihbara-note-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5), app.debugDescription)
        text.typeText("فكرة")
        shot(app, "M6-V08-note-L")
        app.buttons["mihbara-note-save"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 8))
        XCTAssertFalse(card.exists)
        XCTAssertFalse(app.descendants(matching: .any)["mihbara-reader-toast"].buttons["undo-button"].exists, app.debugDescription)
        sleep(1); shot(app, "M6-V08-saved-L")
    }

    func testReaderShowsUnmarkedAyahWithItsOriginalInlineText() throws {
        continueAfterFailure = false
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "scan-order-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixture)); app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        useReaderMode(app, "scroll")
        // FB-39: the paragraph with an inline <em> ayah is drawn in full (screenshot below, checked 6 Nov), but WebKit
        // exposes it to the accessibility tree only as «.»; the next plain paragraph proves the chapter rendered in place.
        let next = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "فقرة ثانية")).firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 20), app.debugDescription)
        shot(app, "M6-21-unmarked-ayah-reader-L")
        app.buttons["mihbara-reader-close"].tap()
    }

    func testReaderColoursVersesAndOpensFootnoteInPlace() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL)); app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        useReaderMode(app, "scroll")
        // The verse is set in the Mushaf script (its own letter forms), so the paragraph is found by its reference.
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "[العلق")).firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        shot(app, "M6-V09-verse-L")
        let marker = app.links["١"].firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 5), app.debugDescription)
        let closeReader = app.buttons["mihbara-reader-close"]
        let readerFooter = app.descendants(matching: .any)["mihbara-reader-print-page"]
        XCTAssertTrue(readerFooter.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(readerFooter.label.contains("٤٥٣"), readerFooter.label)
        marker.tap()
        let card = app.descendants(matching: .any)["mihbara-footnote-card"]
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(closeReader.exists, "The footnote should have a clear page without reader chrome.\n\(app.debugDescription)")
        XCTAssertFalse(readerFooter.exists, "The reader footer should leave room to read behind the footnote.\n\(app.debugDescription)")
        let text = app.staticTexts["mihbara-footnote-text"]
        XCTAssertTrue(text.label.contains("هامش تجريبي"), text.label)
        XCTAssertFalse(text.label.contains("عودة إلى المتن"), text.label)
        // The reader stayed on the chapter rather than jumping to the notes file.
        sleep(1); shot(app, "M6-V09-footnote-L")
        let passage = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "القراءة باب يدخل")).firstMatch
        XCTAssertTrue(passage.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertLessThan(passage.frame.minY + passage.frame.height * 0.15, card.frame.minY)
        passage.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.15)).press(forDuration: 1.2)
        let wordCard = app.descendants(matching: .any)["mihbara-word-card"]
        XCTAssertTrue(wordCard.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(card.exists)
        XCTAssertFalse(closeReader.exists)
        app.buttons["mihbara-word-close"].tap()
        XCTAssertTrue(wordCard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(marker.waitForExistence(timeout: 5), app.debugDescription)
        marker.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        app.swipeUp(velocity: .slow)
        sleep(1); shot(app, "M6-V09-footnote-s1-L")
        XCTAssertTrue(card.exists)
        app.buttons["mihbara-footnote-close"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        XCTAssertTrue(closeReader.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(readerFooter.waitForExistence(timeout: 5), app.debugDescription)
        // The swipe behind the card reads on, so the footer follows the page now on screen.
        XCTAssertTrue(readerFooter.label.contains("٤٥٣") || readerFooter.label.contains("٤٥٤"), readerFooter.label)
    }

    func testReaderNightThemeScrollKeepsPlaceAndResets() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL)); app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "القراءة باب يدخل")).firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        sleep(3); shot(app, "M6-V10-open-L")
        app.buttons["mihbara-reader-settings"].tap()
        let auto = app.buttons["mihbara-reader-theme-auto"]
        XCTAssertTrue(auto.waitForExistence(timeout: 5)); XCTAssertTrue(auto.isSelected)
        for theme in ["paper", "warm", "calm", "black"] { XCTAssertTrue(app.buttons["mihbara-reader-theme-\(theme)"].exists, theme) }
        app.buttons["mihbara-reader-theme-night"].tap()
        XCTAssertTrue(app.buttons["mihbara-reader-theme-night"].waitForSelection(timeout: 5))
        app.buttons["mihbara-reader-settings-close"].tap()
        XCTAssertTrue(app.buttons["mihbara-reader-settings-close"].waitForNonExistence(timeout: 5))
        app.buttons["mihbara-reader-contents"].tap()
        let contentsClose = app.buttons["mihbara-reader-contents-close"]
        XCTAssertTrue(contentsClose.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "M6-V19-contents-night-L")
        contentsClose.tap()
        XCTAssertTrue(contentsClose.waitForNonExistence(timeout: 5))
        let marker = app.links["١"].firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 8), app.debugDescription)
        marker.tap()
        let footnote = app.descendants(matching: .any)["mihbara-footnote-card"]
        XCTAssertTrue(footnote.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "M6-V09-footnote-night-L")
        app.buttons["mihbara-footnote-close"].tap()
        XCTAssertTrue(footnote.waitForNonExistence(timeout: 5))
        let paragraph = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "القراءة باب يدخل")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 8), app.debugDescription)
        paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.15)).press(forDuration: 1.2)
        let wordCard = app.descendants(matching: .any)["mihbara-word-card"]
        XCTAssertTrue(wordCard.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "M6-V08-card-night-L")
        app.buttons["mihbara-word-note"].tap()
        let noteEditor = app.textViews["mihbara-note-text"]
        XCTAssertTrue(noteEditor.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "M6-V08-note-night-L")
        app.buttons["mihbara-note-cancel"].tap()
        XCTAssertTrue(noteEditor.waitForNonExistence(timeout: 5))
        app.buttons["mihbara-word-close"].tap()
        XCTAssertTrue(wordCard.waitForNonExistence(timeout: 5))
        app.buttons["mihbara-reader-settings"].tap()
        XCTAssertTrue(app.buttons["mihbara-reader-mode-scroll"].waitForExistence(timeout: 5))
        app.buttons["mihbara-reader-mode-scroll"].tap()
        XCTAssertTrue(app.buttons["mihbara-reader-mode-scroll"].waitForSelection(timeout: 5))
        shot(app, "M6-V10-sheet-night-L")
        app.buttons["mihbara-reader-settings-close"].tap()
        let printPage = app.staticTexts["mihbara-reader-print-page"]
        XCTAssertTrue(printPage.waitForExistence(timeout: 8))
        sleep(2)
        XCTAssertTrue(printPage.label.contains("٤٥٣"), printPage.label)
        shot(app, "M6-V10-night-scroll-L")
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "القراءة باب يدخل")).firstMatch.swipeUp(velocity: .slow)
        sleep(2); shot(app, "M6-V10-night-scroll-s1-L")
        app.swipeUp(velocity: .slow)
        sleep(2); shot(app, "M6-V10-night-scroll-s2-L")
        app.buttons["mihbara-reader-settings"].tap()
        if !app.buttons["mihbara-reader-reset"].exists { app.buttons["mihbara-reader-more"].tap() }
        let reset = app.buttons["mihbara-reader-reset"]
        for _ in 0..<4 where !reset.isHittable { app.swipeUp(velocity: .slow) }
        reset.tap()
        for _ in 0..<4 { app.swipeDown(velocity: .slow); if app.buttons["mihbara-reader-theme-auto"].isHittable { break } }
        XCTAssertTrue(app.buttons["mihbara-reader-theme-auto"].waitForSelection(timeout: 5))
        XCTAssertTrue(app.buttons["mihbara-reader-mode-pages"].isSelected)
    }

    func testEnglishReaderAutoScrollAdvancesAndStopsFromGlassControls() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "english-import-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL)); app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        let paragraph = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "This is original synthetic fixture text")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 20), app.debugDescription)

        app.buttons["mihbara-reader-settings"].tap()
        let slow = app.buttons["mihbara-reader-autoScroll-slow"]
        XCTAssertFalse(slow.exists, "Speed choices belong to scrolling mode")
        let scroll = app.buttons["mihbara-reader-mode-scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 5)); scroll.tap()
        XCTAssertTrue(scroll.waitForSelection(timeout: 5))
        reach(app, slow)
        XCTAssertTrue(slow.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-reader-autoScroll-off"].isSelected)
        slow.tap()
        XCTAssertTrue(slow.waitForSelection(timeout: 5), app.debugDescription)
        shot(app, "M6-V22-auto-scroll-sheet-L")

        let fast = app.buttons["mihbara-reader-autoScroll-fast"]
        for _ in 0..<4 where !fast.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(fast.waitForExistence(timeout: 5), app.debugDescription); fast.tap()
        XCTAssertTrue(fast.waitForSelection(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-reader-mode-scroll"].isSelected, app.debugDescription)
        app.buttons["mihbara-reader-settings-close"].tap()

        let player = app.descendants(matching: .any)["mihbara-auto-scroll-player"]
        let position = app.staticTexts["mihbara-auto-scroll-position"]
        XCTAssertTrue(player.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(position.waitForExistence(timeout: 5), app.debugDescription)
        let firstPosition = position.label
        let advanced = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", firstPosition), object: position)
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 14), .completed, app.debugDescription)

        let pause = app.buttons["mihbara-auto-scroll-play-pause"]
        pause.tap()
        XCTAssertTrue(app.staticTexts["التمرير متوقف مؤقتًا"].waitForExistence(timeout: 4), app.debugDescription)
        pause.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "تمرير تلقائي")).firstMatch.waitForExistence(timeout: 4), app.debugDescription)
        app.buttons["mihbara-auto-scroll-stop"].tap()
        XCTAssertTrue(player.waitForNonExistence(timeout: 5), app.debugDescription)

        app.buttons["mihbara-reader-settings"].tap()
        XCTAssertTrue(app.buttons["mihbara-reader-autoScroll-off"].waitForSelection(timeout: 5), app.debugDescription)
        app.buttons["mihbara-reader-settings-close"].tap()
    }

    func testFocusReaderAdvancesOneParagraphAndKeepsReadingChromeOutOfSight() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL)); app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        let paragraph = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "القراءة باب يدخل")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 20), app.debugDescription)
        app.buttons["mihbara-reader-settings"].tap()
        let calm = app.buttons["mihbara-reader-theme-calm"]
        XCTAssertTrue(calm.waitForExistence(timeout: 5), app.debugDescription); calm.tap()
        XCTAssertTrue(calm.waitForSelection(timeout: 5), app.debugDescription)
        let focus = app.buttons["mihbara-reader-mode-focus"]
        XCTAssertTrue(focus.waitForExistence(timeout: 5), app.debugDescription); focus.tap()
        XCTAssertTrue(focus.waitForSelection(timeout: 5), app.debugDescription)
        app.buttons["mihbara-reader-settings-close"].tap()

        let previous = app.buttons["mihbara-focus-previous"]
        let next = app.buttons["mihbara-focus-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["mihbara-reader-footer-value"].waitForExistence(timeout: 5), app.debugDescription)
        let marker = app.links["١"].firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 5), app.debugDescription)
        marker.tap()
        let footnote = app.descendants(matching: .any)["mihbara-footnote-card"]
        XCTAssertTrue(footnote.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertLessThan(paragraph.frame.minY + paragraph.frame.height * 0.15, footnote.frame.minY)
        paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.15)).tap()
        XCTAssertTrue(footnote.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(next.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["mihbara-reader-settings"].exists)
        next.tap()
        let positionReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != ''"), object: next)
        XCTAssertEqual(XCTWaiter.wait(for: [positionReady], timeout: 8), .completed, app.debugDescription)
        let initialPosition = next.value as? String ?? ""
        XCTAssertFalse(initialPosition.isEmpty, "Advancing focus should expose its paragraph position\n\(app.debugDescription)")
        XCTAssertTrue(previous.exists)
        XCTAssertFalse(app.buttons["mihbara-reader-settings"].exists, "Focus mode should hide its reading chrome")
        shot(app, "M6-V11-focus-L")

        next.tap()
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", initialPosition), object: next)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 8), .completed, app.debugDescription)
        shot(app, "M6-V11-focus-s1-L")

        let nextMove = next.value as? String ?? ""
        next.tap()
        let movedAgain = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", nextMove), object: next)
        XCTAssertEqual(XCTWaiter.wait(for: [movedAgain], timeout: 8), .completed, app.debugDescription)
        sleep(1)
        shot(app, "M6-V11-focus-s2-L")
    }

    func testArabicListeningReadsParagraphsAndOffersSpeedControls() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "arabic-reader-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL)); app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "القراءة باب يدخل")).firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        let listen = app.buttons["mihbara-reader-listen"]
        XCTAssertTrue(listen.waitForExistence(timeout: 8), app.debugDescription); listen.tap()
        let player = app.descendants(matching: .any)["mihbara-listening-player"]
        if player.waitForExistence(timeout: 8) {
            let closeReader = app.buttons["mihbara-reader-close"]
            XCTAssertFalse(closeReader.exists, "The reader header should stay out of the listening view.\n\(app.debugDescription)")
            let paragraph = app.staticTexts["mihbara-listening-paragraph"]
            XCTAssertTrue(paragraph.waitForExistence(timeout: 5), app.debugDescription)
            let paragraphLabel = paragraph.label.filter { !["\u{2068}", "\u{2069}"].contains(String($0)) }
            XCTAssertTrue(paragraphLabel.contains("صوت عربي من جهازك"), app.debugDescription)
            XCTAssertTrue(paragraphLabel.contains("الفقرة"), app.debugDescription)
            XCTAssertTrue(app.buttons["mihbara-listening-speed-1"].exists, app.debugDescription)
            shot(app, "M6-V21-listening-L")

            let faster = app.buttons["mihbara-listening-speed-1_5"]
            XCTAssertTrue(faster.waitForExistence(timeout: 5), app.debugDescription); faster.tap()
            XCTAssertEqual(faster.value as? String, "السرعة الحالية", app.debugDescription)
            let pause = app.buttons["mihbara-listening-play-pause"]
            pause.tap()
            XCTAssertEqual(app.staticTexts["mihbara-listening-title"].label, "القراءة متوقفة مؤقتًا", app.debugDescription)
            pause.tap()
            app.buttons["mihbara-listening-stop"].tap()
            XCTAssertTrue(player.waitForNonExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(closeReader.waitForExistence(timeout: 5), "Stopping listening must restore the reader header.\n\(app.debugDescription)")
        } else {
            let alert = app.alerts["القارئ"]
            XCTAssertTrue(alert.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "لا يتوفر صوت عربي")).firstMatch.exists, app.debugDescription)
            alert.buttons["حسنًا"].tap()
        }
    }

    func testEnglishWordCardSavesItsContextAndOnlyOffersSupportedTranslation() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "english-import-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL)); app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        let paragraph = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "This is original synthetic fixture text")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 20), app.debugDescription)
        waitUntilStill(paragraph)
        paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.14)).press(forDuration: 0.8)
        let card = app.descendants(matching: .any)["mihbara-word-card"]
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        let word = app.staticTexts["mihbara-word-title"]
        XCTAssertTrue(word.exists)
        XCTAssertEqual(word.label.split(whereSeparator: \.isWhitespace).count, 1, app.debugDescription)
        let savedWord = word.label
        XCTAssertTrue(app.buttons["mihbara-word-save"].waitForExistence(timeout: 5), app.debugDescription)
        // The device dictionary is offered only when it has the word; otherwise the card says nothing negative.
        XCTAssertFalse(app.staticTexts["لا يوجد تعريف لهذه الكلمة في قاموس الجهاز"].exists, app.debugDescription)
        shot(app, "M6-V14-word-L")
        app.buttons["mihbara-word-save"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 8), app.debugDescription)
        app.terminate()
        app.launch()
        open(app)
        let continueBook = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(continueBook.waitForExistence(timeout: 10), app.debugDescription); reach(app, continueBook); continueBook.tap()
        let reopenedParagraph = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "This is original synthetic fixture text")).firstMatch
        XCTAssertTrue(reopenedParagraph.waitForExistence(timeout: 20), app.debugDescription)
        // A press while the reopened page is still settling becomes a dragged selection across the line.
        waitUntilStill(reopenedParagraph)
        reopenedParagraph.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.14)).press(forDuration: 0.8)
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(word.label, savedWord, "Reopen the same selected word after app relaunch")
        XCTAssertTrue(app.staticTexts["mihbara-word-saved"].waitForExistence(timeout: 5), app.debugDescription)

        let translate = app.buttons["mihbara-word-translate"]
        let needsDownload = app.descendants(matching: .any)["mihbara-translation-download"]
        let checking = app.descendants(matching: .any)["mihbara-translation-checking"]
        if translate.waitForExistence(timeout: 5) {
            // OR-31: with the language pack on the device, the word's Arabic shows under it with nothing to tap.
            XCTAssertTrue(app.staticTexts["mihbara-word-meaning"].waitForExistence(timeout: 15), app.debugDescription)
            shot(app, "M6-V14-translation-ready-L")
            translate.tap()
            let result = app.staticTexts["mihbara-translation-result"]
            let failure = app.staticTexts["mihbara-translation-error"]
            XCTAssertTrue(result.waitForExistence(timeout: 30) || failure.waitForExistence(timeout: 1), app.debugDescription)
        } else if needsDownload.waitForExistence(timeout: 2) {
            // The pack is offered as an action (iOS asks to download it), never a dead label.
            XCTAssertTrue(app.buttons["mihbara-translation-download"].exists, app.debugDescription)
            XCTAssertFalse(translate.exists)
            shot(app, "M6-V14-translation-download-L")
        } else {
            XCTAssertFalse(checking.exists, app.debugDescription)
            XCTAssertFalse(translate.exists, app.debugDescription)
        }
    }

    /// Waits until the element keeps the same frame for half a second (at most 10 s): the page has finished laying out.
    private func waitUntilStill(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        var last = element.frame, stillSince = Date(), deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            let now = element.frame
            if now != last { last = now; stillSince = Date() } else if Date().timeIntervalSince(stillSince) >= 0.5 { return }
        }
        XCTFail("The page kept moving", file: file, line: line)
    }

    func testEnglishEPUBReadsLeftToRightWithItsOwnSettings() throws {
        continueAfterFailure = false
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "english-import-poc", withExtension: "epub"))
        let app = app("reader", epub: try Data(contentsOf: fixtureURL)); app.launch(); open(app)
        let book = app.buttons["mihbara-book-continue"]
        XCTAssertTrue(book.waitForExistence(timeout: 8), app.debugDescription); reach(app, book); book.tap()
        XCTAssertTrue(app.buttons["mihbara-reader-close"].waitForExistence(timeout: 20), app.debugDescription)
        sleep(4); shot(app, "M6-V13-reader-L")
        app.buttons["mihbara-reader-settings"].tap()
        XCTAssertTrue(app.staticTexts["كتاب إنجليزي · إعداداتك للإنجليزي"].waitForExistence(timeout: 5), app.debugDescription)
        let literata = app.buttons["mihbara-reader-font-literata"]
        let atkinson = app.buttons["mihbara-reader-font-atkinsonHyperlegible"]
        XCTAssertTrue(literata.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["mihbara-reader-font-sourceSerif"].exists)
        XCTAssertTrue(atkinson.exists)
        XCTAssertTrue(app.buttons["mihbara-reader-font-ibmPlexSerif"].exists)
        XCTAssertTrue(literata.isSelected)
        XCTAssertFalse(app.buttons["mihbara-reader-font-amiri"].exists)
        shot(app, "M6-V13-sheet-L")
        let more = app.buttons["mihbara-reader-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), app.debugDescription); more.tap()
        atkinson.tap()
        XCTAssertTrue(atkinson.waitForSelection(timeout: 5), app.debugDescription)
        app.buttons["mihbara-reader-size-6"].tap()
        XCTAssertTrue(app.buttons["mihbara-reader-size-6"].waitForSelection(timeout: 5))
        for _ in 0..<5 where !app.buttons["mihbara-reader-lineSpacing-4"].isHittable { app.swipeUp(velocity: .slow) }
        app.buttons["mihbara-reader-lineSpacing-4"].tap()
        app.buttons["mihbara-reader-margins-1"].tap()
        let justify = app.switches["mihbara-reader-justify"]
        let heavier = app.switches["mihbara-reader-heavier"]
        let hyphenation = app.switches["mihbara-reader-hyphenation"]
        let wordSpacing = app.switches["mihbara-reader-wordSpacing"]
        XCTAssertTrue(justify.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(hyphenation.value as? String, "1")
        for _ in 0..<5 where !wordSpacing.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(wordSpacing.isHittable, app.debugDescription)
        hyphenation.tap()
        XCTAssertTrue(hyphenation.waitForValue("0", timeout: 5), app.debugDescription)
        wordSpacing.tap()
        XCTAssertTrue(wordSpacing.waitForValue("1", timeout: 5), app.debugDescription)
        heavier.tap()
        XCTAssertTrue(heavier.waitForValue("1", timeout: 5), app.debugDescription)
        let percentage = app.buttons["mihbara-reader-footer-percentage"]
        XCTAssertTrue(percentage.waitForExistence(timeout: 5), app.debugDescription)
        percentage.tap()
        XCTAssertTrue(percentage.waitForSelection(timeout: 5))
        shot(app, "M6-V13-sheet-s1-L")
        let reset = app.buttons["mihbara-reader-reset"]
        for _ in 0..<5 where !reset.isHittable { app.swipeUp(velocity: .slow) }
        reset.tap()
        XCTAssertTrue(literata.waitForSelection(timeout: 5))
        XCTAssertTrue(app.buttons["mihbara-reader-size-4"].waitForSelection(timeout: 5))
        XCTAssertTrue(app.buttons["mihbara-reader-lineSpacing-2"].isSelected)
        XCTAssertTrue(app.buttons["mihbara-reader-margins-2"].isSelected)
        XCTAssertTrue(app.buttons["mihbara-reader-footer-remaining"].isSelected)
        XCTAssertEqual(justify.value as? String, "1")
        XCTAssertEqual(heavier.value as? String, "0")
        XCTAssertEqual(hyphenation.value as? String, "1")
        XCTAssertEqual(wordSpacing.value as? String, "0")
        app.buttons["mihbara-reader-settings-close"].tap()
        XCTAssertTrue(app.staticTexts["mihbara-reader-footer-value"].waitForExistence(timeout: 5))
        app.buttons["mihbara-reader-close"].tap()
        XCTAssertTrue(app.buttons["mihbara-add-paper"].waitForExistence(timeout: 10), app.debugDescription)
    }
}

private extension XCUIElement {
    func waitForValue(_ value: String, timeout: TimeInterval) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: self)], timeout: timeout) == .completed
    }
    func waitForLabel(_ label: String, timeout: TimeInterval) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: self)], timeout: timeout) == .completed
    }
    func waitForSelection(timeout: TimeInterval) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: self)], timeout: timeout) == .completed
    }
}
