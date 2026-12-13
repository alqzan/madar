import XCTest
import MadarCore
import MadarPrayer
@testable import Madar

/// Travel detection rules that do not need a device location: reading freshness, newest-request wins,
/// the distance rule, the «مقيم هنا» answer and the Qatar start defaults. Expected values come from the spec (RP7, RP4, the 80 km default).
@MainActor final class TravelDetectionPolicyTests: XCTestCase {
    private let riyadh = try! ActivePlace(latitude: 24.7136, longitude: 46.6753, timeZoneID: "Asia/Riyadh")
    private let doha = try! ActivePlace(latitude: 25.2854, longitude: 51.5310, timeZoneID: "Asia/Qatar")

    override func setUp() {
        super.setUp()
        TravelRule.clearDecline()
    }
    override func tearDown() {
        TravelRule.clearDecline()
        super.tearDown()
    }

    func testReadingOlderThanFiveMinutesIsNotCurrent() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(TravelReadingPolicy.isFresh(readingAt: now.addingTimeInterval(-60), now: now))
        XCTAssertTrue(TravelReadingPolicy.isFresh(readingAt: now.addingTimeInterval(-300), now: now))
        XCTAssertFalse(TravelReadingPolicy.isFresh(readingAt: now.addingTimeInterval(-301), now: now))
        XCTAssertFalse(TravelReadingPolicy.isFresh(readingAt: now.addingTimeInterval(120), now: now), "a reading from the future is not trusted")
    }

    func testOnlyTheNewestRequestMayWriteTheResult() {
        XCTAssertFalse(TravelReadingPolicy.accepts(requestID: 1, latestRequestID: 2), "a late answer to an older check is dropped")
        XCTAssertTrue(TravelReadingPolicy.accepts(requestID: 2, latestRequestID: 2))
    }

    func testDohaIsAwayFromRiyadhAndHomeIsNot() {
        XCTAssertTrue(TravelRule.isAway(home: riyadh, current: doha, thresholdKm: 80))
        XCTAssertFalse(TravelRule.isAway(home: riyadh, current: riyadh, thresholdKm: 80))
    }

    func testQatarStartsWithItsMethodAndName() {
        XCTAssertEqual(TravelRule.suggestedMethod(country: "QA"), .qatar)
        XCTAssertEqual(TravelRule.suggestedMethod(country: "qa"), .qatar)
        XCTAssertEqual(TravelRule.methodName(.qatar), "قطر")
    }

    func testDeclineStaysInsideTheResidencyAndIsReleasedOnLeaving() {
        TravelRule.decline(doha)
        XCTAssertTrue(TravelRule.declined(near: doha, thresholdKm: 80), "the same place stays answered")
        let insideResidency = try! ActivePlace(latitude: 25.10, longitude: 51.40, timeZoneID: "Asia/Qatar") // about 20 km away
        XCTAssertTrue(TravelRule.declined(near: insideResidency, thresholdKm: 80), "no second question inside the residency")
        XCTAssertFalse(TravelRule.declined(near: riyadh, thresholdKm: 80), "leaving the radius releases the answer")
    }
}
