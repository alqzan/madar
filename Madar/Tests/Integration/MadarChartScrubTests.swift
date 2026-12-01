import XCTest
@testable import Madar

/// Pure mapping behind «رسوم تلمسها»: finger x to column index, left to right and right to left.
final class MadarChartScrubTests: XCTestCase {
    func testCustomMappingCanLeavePartOfTheChartUnselected() {
        let location = CGPoint(x: 60, y: 15)
        XCTAssertEqual(MadarChartScrub.selectedIndex(at: location, width: 100, count: 5, rightToLeft: true), 2)
        XCTAssertNil(MadarChartScrub.selectedIndex(at: location, width: 100, count: 5, rightToLeft: true) { _, _, _ in nil })
        XCTAssertEqual(MadarChartScrub.selectedIndex(at: location, width: 100, count: 5, rightToLeft: true) { _, _, _ in 4 }, 4)
    }

    func testHiddenOrUnmeasuredChartDoesNotInvokeCustomMapping() {
        let location = CGPoint(x: 60, y: 15)
        let map: MadarChartScrub.LocationMap = { _, _, _ in
            XCTFail("A chart with no selectable points must not run the point mapper")
            return 0
        }
        XCTAssertNil(MadarChartScrub.selectedIndex(at: location, width: 100, count: 0, rightToLeft: true, map: map))
        XCTAssertNil(MadarChartScrub.selectedIndex(at: location, width: 0, count: 5, rightToLeft: true, map: map))
    }

    func testLeftToRightMapsColumnsInOrder() {
        // Five columns over 100 pt: 20 pt each.
        XCTAssertEqual(MadarChartScrub.index(x: 0, width: 100, count: 5, rightToLeft: false), 0)
        XCTAssertEqual(MadarChartScrub.index(x: 19, width: 100, count: 5, rightToLeft: false), 0)
        XCTAssertEqual(MadarChartScrub.index(x: 21, width: 100, count: 5, rightToLeft: false), 1)
        XCTAssertEqual(MadarChartScrub.index(x: 59, width: 100, count: 5, rightToLeft: false), 2)
        XCTAssertEqual(MadarChartScrub.index(x: 99, width: 100, count: 5, rightToLeft: false), 4)
    }

    func testRightToLeftStartsOnTheRight() {
        XCTAssertEqual(MadarChartScrub.index(x: 99, width: 100, count: 5, rightToLeft: true), 0)
        XCTAssertEqual(MadarChartScrub.index(x: 81, width: 100, count: 5, rightToLeft: true), 0)
        XCTAssertEqual(MadarChartScrub.index(x: 79, width: 100, count: 5, rightToLeft: true), 1)
        XCTAssertEqual(MadarChartScrub.index(x: 0, width: 100, count: 5, rightToLeft: true), 4)
    }

    func testOutsideTheChartClampsToEdges() {
        XCTAssertEqual(MadarChartScrub.index(x: -40, width: 100, count: 5, rightToLeft: false), 0)
        XCTAssertEqual(MadarChartScrub.index(x: 250, width: 100, count: 5, rightToLeft: false), 4)
        XCTAssertEqual(MadarChartScrub.index(x: -40, width: 100, count: 5, rightToLeft: true), 4)
        XCTAssertEqual(MadarChartScrub.index(x: 250, width: 100, count: 5, rightToLeft: true), 0)
    }

    func testGapBetweenColumnsIsCountedAsItsColumn() {
        // Three columns, 2 pt gaps, over 20 pt: columns 5.33 pt wide, pitch 7.33 pt.
        XCTAssertEqual(MadarChartScrub.index(x: 6, width: 20, count: 3, rightToLeft: false, gap: 2), 0)
        XCTAssertEqual(MadarChartScrub.index(x: 8, width: 20, count: 3, rightToLeft: false, gap: 2), 1)
        XCTAssertEqual(MadarChartScrub.index(x: 19, width: 20, count: 3, rightToLeft: false, gap: 2), 2)
    }

    func testInsetTrimsBothEnds() {
        // 100 pt with 10 pt insets: the plot is 80 pt; x = 5 is before the plot and clamps to the first column.
        XCTAssertEqual(MadarChartScrub.index(x: 5, width: 100, count: 4, rightToLeft: false, inset: 10), 0)
        XCTAssertEqual(MadarChartScrub.index(x: 95, width: 100, count: 4, rightToLeft: false, inset: 10), 3)
        XCTAssertEqual(MadarChartScrub.index(x: 31, width: 100, count: 4, rightToLeft: false, inset: 10), 1)
    }

    func testEmptyCountOrWidthReturnsNil() {
        XCTAssertNil(MadarChartScrub.index(x: 10, width: 100, count: 0, rightToLeft: false))
        XCTAssertNil(MadarChartScrub.index(x: 10, width: 0, count: 5, rightToLeft: true))
        XCTAssertNil(MadarChartScrub.index(x: .nan, width: 100, count: 5, rightToLeft: false))
    }

    func testSingleColumnAlwaysZero() {
        XCTAssertEqual(MadarChartScrub.index(x: 0, width: 100, count: 1, rightToLeft: true), 0)
        XCTAssertEqual(MadarChartScrub.index(x: 100, width: 100, count: 1, rightToLeft: false), 0)
    }

    func testCentreOfColumnMapsBackToItsIndex() {
        for rtl in [false, true] {
            for i in 0..<7 {
                let x = MadarChartScrub.centerX(index: i, width: 140, count: 7, rightToLeft: rtl, gap: 4)
                XCTAssertEqual(MadarChartScrub.index(x: x, width: 140, count: 7, rightToLeft: rtl, gap: 4), i, "column \(i) rtl \(rtl)")
            }
        }
    }
}
