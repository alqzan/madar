import XCTest
@testable import Madar

/// Finding 3 (12 Nov): reading the shared draft into the composer must never wipe words typed after the field appeared.
final class DiaryComposerDraftMergeTests: XCTestCase {
    func testStoredDraftIsAppliedWhenNothingWasTyped() {
        XCTAssertEqual(DiaryInlineComposer.merged(stored: "مسودة قديمة", typed: nil), "مسودة قديمة")
        XCTAssertEqual(DiaryInlineComposer.merged(stored: "مسودة قديمة", typed: ""), "مسودة قديمة")
    }
    func testTypedWordsSurviveAnEmptyOrWhitespaceDraft() {
        XCTAssertEqual(DiaryInlineComposer.merged(stored: "", typed: "كتبتُ بسرعة"), "كتبتُ بسرعة")
        XCTAssertEqual(DiaryInlineComposer.merged(stored: "  \n", typed: "كتبتُ بسرعة"), "كتبتُ بسرعة")
    }
    func testTypedWordsFollowAStoredDraftInsteadOfReplacingIt() {
        XCTAssertEqual(DiaryInlineComposer.merged(stored: "الأول", typed: "الثاني"), "الأول\nالثاني")
        XCTAssertEqual(DiaryInlineComposer.merged(stored: "نفسه", typed: "نفسه"), "نفسه")
    }

    func testReturnCommitsOnlyOneTypedNewlineWithWordsAndNotWhileEditing() {
        XCTAssertTrue(DiaryReturnBoundary.shouldCommit(previous: "الفقرة", current: "الفقرة\n", editing: false))
        XCTAssertTrue(DiaryReturnBoundary.shouldCommit(previous: "أولثاني", current: "أول\nثاني", editing: false),
                      "Return separates the current entry even when the caret is in its middle")
        XCTAssertFalse(DiaryReturnBoundary.shouldCommit(previous: "", current: "\n", editing: false))
        XCTAssertFalse(DiaryReturnBoundary.shouldCommit(previous: " \n", current: " \n\n", editing: false))
        XCTAssertFalse(DiaryReturnBoundary.shouldCommit(previous: "النص القديم", current: "النص القديم\n", editing: true))
    }

    func testRichFieldBaselineDistinguishesLoadedContentFromTyping() {
        XCTAssertFalse(DiaryReturnBoundary.shouldHandleChange(currentMarkdown: "**السطر المحفوظ**", baseline: "**السطر المحفوظ**"))
        XCTAssertTrue(DiaryReturnBoundary.shouldHandleChange(currentMarkdown: "مسودة مستقلة\n", baseline: "مسودة مستقلة"))
    }

    func testMultilinePasteOfTwentyLinesRemainsOneDraft() {
        let pasted = (1...20).map { "سطر \($0)" }.joined(separator: "\n")
        XCTAssertFalse(DiaryReturnBoundary.shouldCommit(previous: "", current: pasted, editing: false))
        XCTAssertFalse(DiaryReturnBoundary.shouldCommit(previous: "قبل", current: "قبل\n" + pasted, editing: false))
    }

    func testPasteOverSelectionContainingANewlineNeverCommitsTheOldText() {
        XCTAssertFalse(DiaryReturnBoundary.shouldCommit(previous: "أسرار خاصة", current: "أسرار\nخاصة", editing: false))
        XCTAssertFalse(DiaryReturnBoundary.shouldCommit(previous: "أسرار خاصة", current: "سطر مستبدل\nبنص جديد", editing: false))
        XCTAssertFalse(DiaryReturnBoundary.shouldCommit(previous: "أسرار خاصة", current: "\n", editing: false))
    }

    func testPhotoRetryQueueContainsOnlyFailedSelectionsInOriginalOrder() {
        let selected = ["cover", "first", "second", "last"]
        XCTAssertEqual(DiaryPhotoRetrySelection.failedItems(from: selected, at: IndexSet([1, 3])), ["first", "last"])
        XCTAssertEqual(DiaryPhotoRetrySelection.failedItems(from: selected, at: IndexSet([8])), [])
    }

    func testReadingSharesVisibleTimesForFifteenMinutesFromTheFirstLine() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func line(_ id: String, _ seconds: TimeInterval, kind: String = "normal") -> DiaryDisplayLine {
            .init(id: id, at: start.addingTimeInterval(seconds), text: id, kind: kind)
        }
        let lines = [
            line("first", 0), line("five-minutes", 5 * 60), line("fourteen-fifty-nine", 14 * 60 + 59),
            line("fifteen-minutes", 15 * 60), line("twenty-nine-fifty-nine", 29 * 60 + 59),
            line("room-event", 30 * 60, kind: "quran"), line("after-room", 31 * 60),
            line("new-period", 45 * 60), line("inside-period", 46 * 60), line("next-group", 60 * 60)
        ]
        let visible = DiaryTimelineTimes.visibleLabelIDs(
            lines: lines, displayableLineIDs: Set(lines.map(\.id)), periodLabelIDs: ["new-period"], focusedLineID: nil
        )
        XCTAssertEqual(visible, ["first", "fifteen-minutes", "room-event", "after-room", "new-period", "next-group"])
    }

    func testReadingKeepsTheFocusedLinesExactTimeVisibleInsideItsGroup() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let lines = [
            DiaryDisplayLine(id: "first", at: start, text: "الأولى", kind: "normal"),
            DiaryDisplayLine(id: "focused", at: start.addingTimeInterval(5 * 60), text: "الثانية", kind: "normal")
        ]
        let visible = DiaryTimelineTimes.visibleLabelIDs(
            lines: lines, displayableLineIDs: Set(lines.map(\.id)), periodLabelIDs: [], focusedLineID: "focused"
        )
        XCTAssertEqual(visible, ["first", "focused"])
    }

    func testNonDisplayableMediaDoesNotHideTheFirstVisibleTimeInItsGroup() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let lines = [
            DiaryDisplayLine(id: "gallery-photo", at: start, text: "", kind: "normal"),
            DiaryDisplayLine(id: "written", at: start.addingTimeInterval(5 * 60), text: "سطر ظاهر", kind: "normal"),
            DiaryDisplayLine(id: "next-group", at: start.addingTimeInterval(20 * 60), text: "مجموعة جديدة", kind: "normal")
        ]
        let visible = DiaryTimelineTimes.visibleLabelIDs(
            lines: lines, displayableLineIDs: ["written", "next-group"], periodLabelIDs: [], focusedLineID: nil
        )
        XCTAssertEqual(visible, ["written", "next-group"])
    }

    func testReadingBookmarkRestoresEntryAndFallsBackToNearestRemainingEntry() {
        let saved = DiaryReadingPositionBookmark(entryID: "entry-b", entryIndex: 1, offsetY: 428.5)
        XCTAssertEqual(saved.targetEntryID(in: ["entry-a", "entry-b", "entry-c"]), "entry-b")
        XCTAssertEqual(saved.targetEntryID(in: ["entry-a", "entry-c"]), "entry-c")
        XCTAssertEqual(saved.targetEntryID(in: ["entry-a"]), "entry-a")
        XCTAssertEqual(saved.offsetY, 428.5)
    }
}
