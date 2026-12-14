import XCTest
@testable import Madar

/// Review plan 02 §١–٢: a written line is corrected where it stands, saved at every boundary (another line, another day, the
/// background, leaving the page), and no typed word is lost by touching the wrong place or by a failed save.
final class DiaryLineCorrectionTests: XCTestCase {
    func testSessionCacheRestoresCorrectionAfterTheDayPageIsRebuilt() {
        var cache = DiaryCorrectionDraftCache()
        let pending = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل")
        cache.update(pending)

        // A fresh page owns a fresh correction coordinator, while AppSession retains this transient recovery state.
        var rebuiltPage = DiaryCorrections()
        rebuiltPage.restorePending(try! XCTUnwrap(cache.draft(for: "a")))
        _ = rebuiltPage.begin(id: "a", text: "صباح")

        XCTAssertEqual(rebuiltPage.active, pending)
    }

    func testDelayedSaveFailureDoesNotReplaceNewerSessionDraft() {
        var cache = DiaryCorrectionDraftCache()
        let failedSave = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل")
        let newerTyping = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل جدًا")
        cache.update(newerTyping)

        cache.retainFailure(failedSave)

        XCTAssertEqual(cache.draft(for: "a"), newerTyping)
    }

    func testSuccessfulOlderSaveOnlyClearsTheDraftItSaved() {
        var cache = DiaryCorrectionDraftCache()
        let saved = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل")
        let typedDuringSave = DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل جدًا")
        cache.update(typedDuringSave)

        cache.clear("a", matching: saved)

        XCTAssertEqual(cache.draft(for: "a"), typedDuringSave)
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
        XCTAssertEqual(leaving, DiaryLineCorrection(id: "a", original: "صباح هادئ", text: "صباح هادئ جدًا"))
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
        XCTAssertEqual(corrections.active, DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل"))
        XCTAssertNil(corrections.failed["a"])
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
        corrections.moved(from: "a", to: "r")
        XCTAssertEqual(corrections.end(), DiaryLineCorrection(id: "r", original: "صباح جميل", text: "صباح جميل جدًا"))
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
        XCTAssertEqual(corrections.end(), DiaryLineCorrection(id: "a", original: "صباح", text: "صباح جميل جدًا"))
    }
}
