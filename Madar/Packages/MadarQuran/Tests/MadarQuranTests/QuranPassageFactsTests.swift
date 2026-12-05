import Foundation
import MadarQuran
import XCTest

/// «معي مصحفي» (owner, 4 Dec 2026). Expected values are printed-mushaf facts of the Madinah 15-line Hafs mushaf
/// (1439 edition), not the implementation's output.
@MainActor
final class QuranPassageFactsTests: XCTestCase {
    private func facts(_ first: Int, _ last: Int) throws -> QuranPassageFacts {
        try XCTUnwrap(QuranResourceCatalog.bundled().passageFacts(QuranAyahRange(first: first, last: last)))
    }

    func testAlFatihaIsSevenLinesUnderItsTitleOnPageOne() throws {
        let value = try facts(1, 7)
        XCTAssertEqual(value.segments.map(\.surahID), [1])
        XCTAssertEqual(value.segments.map(\.firstAyah), [1])
        XCTAssertEqual(value.segments.map(\.lastAyah), [7])
        XCTAssertEqual(value.pages, [1])
        XCTAssertEqual(value.juz, [1])
        // Page 1 has eight lines: the surah title, then seven lines of the Fatiha.
        XCTAssertEqual(value.lineCount, 7)
    }

    func testAlKahfOpensPage293InJuzFifteen() throws {
        let value = try facts(2_141, 2_141)
        XCTAssertEqual(value.segments.map(\.surahID), [18])
        XCTAssertEqual(value.segments.first?.firstAyah, 1)
        XCTAssertEqual(value.pages, [293])
        XCTAssertEqual(value.juz, [15])
    }

    func testAyatAlKursiIsOnPage42InJuzThree() throws {
        let value = try facts(262, 262)
        XCTAssertEqual(value.segments.map(\.surahID), [2])
        XCTAssertEqual(value.segments.first?.firstAyah, 255)
        XCTAssertEqual(value.pages, [42])
        XCTAssertEqual(value.juz, [3])
    }

    func testAPageWithNoSurahOpeningIsFifteenLines() throws {
        // Page 285 is inside al-Isra (17:28-38): fifteen lines of ayahs, no title and no basmala.
        let value = try facts(2_057, 2_067)
        XCTAssertEqual(value.segments.map(\.surahID), [17])
        XCTAssertEqual(value.segments.first?.firstAyah, 28)
        XCTAssertEqual(value.segments.first?.lastAyah, 38)
        XCTAssertEqual(value.pages, [285])
        XCTAssertEqual(value.lineCount, 15)
    }

    func testTheLastPageCountsOnlyAyahLines() throws {
        // Page 604 holds al-Ikhlas, al-Falaq and an-Nas: fifteen lines less three titles and three basmalas.
        let value = try facts(6_222, 6_236)
        XCTAssertEqual(value.segments.map(\.surahID), [112, 113, 114])
        XCTAssertEqual(value.segments.map(\.firstAyah), [1, 1, 1])
        XCTAssertEqual(value.segments.map(\.lastAyah), [4, 5, 6])
        XCTAssertEqual(value.pages, [604])
        XCTAssertEqual(value.juz, [30])
        XCTAssertEqual(value.lineCount, 9)
    }

    func testAPassageAcrossTwoPagesNamesBoth() throws {
        // The last ayah of page 285 and the first of page 286.
        let value = try facts(2_067, 2_068)
        XCTAssertEqual(value.pages, [285, 286])
        XCTAssertEqual(value.segments.count, 1)
    }
}
