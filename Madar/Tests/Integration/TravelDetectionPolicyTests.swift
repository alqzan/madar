import XCTest
import MadarCore
import MadarData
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

    func testTripMapUsesOnlyValidStopsFromTheSelectedJourney() {
        let first = Trip(); first.city = "لندن"; first.country = "GB"; first.lat = 51.5074; first.lon = -0.1278
        first.tzID = "Europe/London"; first.start = Date(timeIntervalSince1970: 1_800_000_000)
        let second = Trip(); second.city = "تورنتو"; second.country = "CA"; second.lat = 43.6532; second.lon = -79.3832
        second.tzID = "America/Toronto"; second.start = Date(timeIntervalSince1970: 1_800_086_400); second.journeyID = first.id
        let missing = Trip(); missing.city = "الدوحة"; missing.country = "QA"; missing.lat = 0; missing.lon = 0; missing.tzID = "Asia/Qatar"
        missing.start = Date(timeIntervalSince1970: 1_800_172_800); missing.journeyID = first.id
        let invalid = Trip(); invalid.city = "إحداثيات غير صالحة"; invalid.lat = 100; invalid.lon = 20
        invalid.tzID = "Asia/Qatar"; invalid.start = Date(); invalid.journeyID = first.id
        let oneZeroAxis = Trip(); oneZeroAxis.city = "الدوحة"; oneZeroAxis.country = "QA"; oneZeroAxis.lat = 0; oneZeroAxis.lon = 51.5310
        oneZeroAxis.tzID = "Asia/Qatar"; oneZeroAxis.start = Date(timeIntervalSince1970: 1_800_259_200); oneZeroAxis.journeyID = first.id
        let otherJourney = Trip(); otherJourney.city = "الدوحة"; otherJourney.country = "QA"; otherJourney.lat = 25.2854; otherJourney.lon = 51.5310
        otherJourney.tzID = "Asia/Qatar"; otherJourney.start = Date()

        let stops = BahwTripMapStop.journeyStops(in: [first, second, missing, invalid, oneZeroAxis, otherJourney], containing: second.id)
        XCTAssertEqual(stops.map(\.id), [first.id, second.id, oneZeroAxis.id])
        XCTAssertEqual(stops.map(\.name), ["لندن", "تورنتو", "الدوحة"])
        XCTAssertEqual(stops.last?.latitude, 25.2854, "The map uses the catalog city center, never the saved device fix.")
        XCTAssertEqual(stops.last?.longitude, 51.5310)
        XCTAssertTrue(BahwTripMapStop.journeyStops(in: [otherJourney], containing: UUID()).isEmpty)
    }
}
