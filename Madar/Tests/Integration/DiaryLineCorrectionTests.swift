import XCTest
import SwiftData
import MadarData
import MadarCommands
@testable import Madar

/// Review plan 02 §١–٢: a written line is corrected where it stands, saved at every boundary (another line, another day, the
/// background, leaving the page), and no typed word is lost by touching the wrong place or by a failed save.
final class DiaryLineCorrectionTests: XCTestCase {
    func testSessionCacheRestoresCorrectionAfterTheDayPageIsRebuilt() {
        var cache = DiaryCorrectionDraftCache()
        let pending = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل", generation: 1)
        cache.update(pending)
        cache.markSaving(pending)
        cache.retainFailure(pending)

        // A fresh page owns a fresh correction coordinator, while AppSession retains this transient recovery state.
        var rebuiltPage = DiaryCorrections()
        rebuiltPage.restorePending(try! XCTUnwrap(cache.failedDrafts(for: ["a"]).first))
        _ = rebuiltPage.begin(id: "a", text: "صباح")

        XCTAssertEqual(rebuiltPage.active, pending)
    }

    func testDelayedSaveFailureDoesNotReplaceNewerSessionDraft() {
        var cache = DiaryCorrectionDraftCache()
        let failedSave = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل", generation: 1)
        let newerTyping = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل جدًا", generation: 2)
        cache.update(newerTyping)

        cache.retainFailure(failedSave)

        XCTAssertEqual(cache.draft(for: "a"), newerTyping)
        XCTAssertTrue(cache.failedDrafts(for: ["a"]).isEmpty, "An older attempt cannot label newer, unsaved typing as a failed save")
    }

    func testRevertBeforeQueuedSaveCancelsTheOlderDraft() {
        var cache = DiaryCorrectionDraftCache()
        let queued = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل", generation: 1)
        let reverted = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح", generation: 2)
        cache.update(queued)
        cache.update(reverted)
        cache.discard(reverted)

        XCTAssertNil(cache.queuedSave(queued), "The queued write must not race ahead of a newer revert")
        XCTAssertNil(cache.draft(for: "a"))
    }

    func testRevertDuringSubmittedSaveFollowsItsNewRevision() {
        var cache = DiaryCorrectionDraftCache()
        let submitted = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل", generation: 1)
        let reverted = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح", generation: 2)
        cache.update(submitted)
        cache.markSaving(submitted)
        XCTAssertEqual(cache.queuedSave(submitted), submitted)
        cache.markSubmitted(submitted)
        cache.update(reverted)
        cache.discard(reverted)

        let followUp = try! XCTUnwrap(cache.complete(submitted, revisionID: "revision"))
        XCTAssertEqual(followUp, DiaryLineCorrection(id: "revision", original: "صباح جميل", text: "صباح", generation: 2))
        XCTAssertEqual(cache.queuedSave(followUp), followUp)
    }

    func testFailureAfterRevertDoesNotResurrectTheOldDraft() {
        var cache = DiaryCorrectionDraftCache()
        let submitted = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل", generation: 1)
        let reverted = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح", generation: 2)
        cache.update(submitted)
        cache.markSubmitted(submitted)
        cache.update(reverted)
        cache.discard(reverted)

        cache.retainFailure(submitted)

        XCTAssertNil(cache.draft(for: "a"))
        XCTAssertTrue(cache.failedDrafts(for: ["a"]).isEmpty)
    }

    @MainActor func testStoreReplacementClearsSessionDraftAndRejectsOldContainerSave() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryCorrectionStores-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let oldContainer = try MadarContainerFactory.makeLocal(at: root.appending(path: "old"))
        let newContainer = try MadarContainerFactory.makeLocal(at: root.appending(path: "new"))
        let app = try AppSession(container: oldContainer, groupDirectory: root)
        app.authorizeProtectedData()
        let draft = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل", generation: 1)
        app.updateDiaryCorrectionDraft(draft)

        app.bindContainer(newContainer)

        XCTAssertNil(app.diaryCorrectionDraft(for: "a"), "A correction from the previous store must not appear in the replacement store")
        do {
            _ = try await AppDiaryService(app: app).edit("a", text: "صباح جميل", expectedContainer: oldContainer)
            XCTFail("The old store must reject a queued correction")
        } catch is CancellationError {
        }
    }

    @MainActor func testTwoCorrectionsBeforeFreezeKeepFollowingTheStoredLine() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryCorrectionRepeat-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let written = ISO8601DateFormatter().date(from: "2026-10-15T22:00:00+03:00")!
        app.diaryBoundaryUITestClockOverride = written
        try await app.executeDiaryCommand("diary.appendLine", payload: ["text": .string("كتبت مساءً"), "day": .string("today")])
        let original = try XCTUnwrap(try ModelContext(container).fetch(FetchDescriptor<Entry>()).first)

        let service = AppDiaryService(app: app)
        let firstHead = try await service.edit(original.id.uuidString, text: "كتبت مساءً ثم أضفت كلمة", expectedContainer: container)
        XCTAssertEqual(firstHead, original.id.uuidString, "Before the freeze the stored entry keeps its id.")
        let secondHead = try await service.edit(firstHead, text: "كتبت مساءً ثم أضفت كلمة ثانية", expectedContainer: container)

        let rows = try ModelContext(container).fetch(FetchDescriptor<Entry>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
        XCTAssertEqual(secondHead, original.id.uuidString)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.id, original.id)
        XCTAssertEqual(rows.first?.text, "كتبت مساءً ثم أضفت كلمة ثانية")
    }

    func testSuccessfulOlderSaveRebasesNewerTextAndSkipsDuplicateQueuedSave() {
        var cache = DiaryCorrectionDraftCache()
        let saved = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل", generation: 1)
        let typedDuringSave = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل جدًا", generation: 2)
        cache.update(saved)
        cache.markSaving(saved)
        cache.update(typedDuringSave)

        cache.complete(saved, revisionID: "revision")

        let rebased = DiaryLineCorrection(id: "revision", original: "صباح جميل", text: "صباح جميل جدًا", generation: 2)
        XCTAssertEqual(cache.draft(for: "a"), rebased)
        XCTAssertEqual(cache.queuedSave(typedDuringSave), rebased)
        cache.complete(rebased, revisionID: "revision")
        XCTAssertNil(cache.queuedSave(typedDuringSave), "A queued copy of the completed edit is not applied twice")
    }

    func testUnchangedOrClearedWordsAreNeverSaved() {
        var corrections = DiaryCorrections()
        _ = corrections.begin(id: "a", text: "صباح هادئ")
        XCTAssertNil(corrections.end(), "An untouched line is not rewritten")
        _ = corrections.begin(id: "a", text: "صباح هادئ")
        corrections.type("  \n")
        XCTAssertNil(corrections.end(), "Clearing the words never deletes the line or its attachments")
    }

    func testTouchingAnotherLineSavesTheOneBeingLeft() {
        var corrections = DiaryCorrections()
        _ = corrections.begin(id: "a", text: "صباح هادئ")
        corrections.type("صباح هادئ جدًا")
        let leaving = corrections.begin(id: "b", text: "غداء")
        XCTAssertEqual(leaving, DiaryLineCorrection(id: "a", original: "صباح هادئ", text: "صباح هادئ جدًا", generation: 1))
        XCTAssertEqual(corrections.active?.id, "b")
        XCTAssertEqual(corrections.active?.text, "غداء")
        XCTAssertNil(corrections.begin(id: "b", text: "غداء"), "Touching the line already open changes nothing")
    }

    func testAFailedSaveKeepsTheWordsAndReopensWithThem() {
        var corrections = DiaryCorrections()
        _ = corrections.begin(id: "a", text: "صباح")
        corrections.type("صباح جميل")
        let leaving = try! XCTUnwrap(corrections.end())
        corrections.started(leaving)
        corrections.finished(leaving, saved: false)
        XCTAssertEqual(corrections.failed["a"]?.text, "صباح جميل", "The unsaved words stay on the page")
        // Touching the line again opens the unsaved words, not the stored ones.
        _ = corrections.begin(id: "a", text: "صباح")
        XCTAssertEqual(corrections.active, DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل", generation: 1))
        XCTAssertNotNil(corrections.failed["a"], "Reopening without typing keeps the explicit retry available if the page is closed")
    }

    func testReopeningALineWhileItsSaveIsUnderWayStartsFromTheNewerWords() {
        var corrections = DiaryCorrections()
        _ = corrections.begin(id: "a", text: "صباح")
        corrections.type("صباح جميل")
        let leaving = try! XCTUnwrap(corrections.begin(id: "b", text: "غداء"))
        corrections.started(leaving)
        // The page still shows the stored words until the save lands; the field must not start from them.
        _ = corrections.begin(id: "a", text: "صباح")
        XCTAssertEqual(corrections.active?.text, "صباح جميل")
        corrections.finished(leaving, saved: true)
        XCTAssertNil(corrections.end(), "Nothing new was typed after the save")
    }

    /// A memory's day is closed: its corrected line becomes a new row. Words typed after reopening it during the save follow the new row
    /// (saving them under the old id would be refused and they would sit under a line that is no longer drawn).
    func testAReopenedLineFollowsItsRevisionRow() {
        var corrections = DiaryCorrections()
        _ = corrections.begin(id: "a", text: "صباح")
        corrections.type("صباح جميل")
        let leaving = try! XCTUnwrap(corrections.begin(id: "b", text: "غداء"))
        corrections.started(leaving)
        _ = corrections.begin(id: "a", text: "صباح")
        corrections.type("صباح جميل جدًا")
        corrections.finished(leaving, saved: true)
        corrections.moved(from: "a", to: "r", after: leaving)
        XCTAssertEqual(corrections.end(), DiaryLineCorrection(id: "r", original: "صباح جميل", text: "صباح جميل جدًا", generation: 2))
    }

    func testAFailureOnTheLineBeingTypedAgainDoesNotStealIt() {
        var corrections = DiaryCorrections()
        _ = corrections.begin(id: "a", text: "صباح")
        corrections.type("صباح جميل")
        let leaving = try! XCTUnwrap(corrections.end())
        corrections.started(leaving)
        _ = corrections.begin(id: "a", text: "صباح")
        corrections.type("صباح جميل جدًا")
        corrections.finished(leaving, saved: false)
        XCTAssertNil(corrections.failed["a"], "The open field already holds those words and more")
        XCTAssertEqual(corrections.end(), DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل جدًا", generation: 2))
    }
}
