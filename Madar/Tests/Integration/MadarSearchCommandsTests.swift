import XCTest
import SwiftData
import MadarCore
import MadarData
@testable import Madar

/// Owner, 30 Nov 2026 («البحث يصير أوامر»): what is typed in «ابحث في مدار» is offered as a command only when it plainly
/// is one, and a hidden room offers none.
final class MadarSearchCommandsTests: XCTestCase {
    private let all = Set(MadarSearchHit.Room.allCases)

    func testAnAmountOffersAnExpenseSheetPrefilledInMinorUnits() throws {
        for text in ["مصروف قهوة ١٥", "قهوة 15", "١٥ قهوة"] {
            let command = try XCTUnwrap(MadarSearchCommands.commands(for: text, rooms: all, currencyExponent: 2).first, text)
            XCTAssertEqual(command.id, "expense", text)
            guard case .open(let url) = command.action else { return XCTFail(text) }
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            XCTAssertEqual(url.host(), "mal", text)
            XCTAssertEqual(items.first { $0.name == "amount" }?.value, "1500", text)
            XCTAssertEqual(items.first { $0.name == "merchant" }?.value, "قهوة", text)
        }
        for (text, minor) in [("٢٥٫٥", "2550"), ("٥", "500")] {
            let bare = try XCTUnwrap(MadarSearchCommands.commands(for: text, rooms: all, currencyExponent: 2).first)
            guard case .open(let url) = bare.action else { return XCTFail(text) }
            XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems, [URLQueryItem(name: "amount", value: minor)])
        }
        XCTAssertTrue(MadarSearchCommands.commands(for: "مصروف ٠", rooms: all, currencyExponent: 2).isEmpty)
    }

    func testDiaryLineWriteAndWirdNeedTheirWord() {
        XCTAssertEqual(MadarSearchCommands.commands(for: "سطر: يوم هادئ", rooms: all, currencyExponent: 2).map(\.action), [.diaryLine("يوم هادئ")])
        XCTAssertEqual(MadarSearchCommands.commands(for: "اكتب", rooms: all, currencyExponent: 2).map(\.id), ["diary-write"])
        XCTAssertEqual(MadarSearchCommands.commands(for: "ورد", rooms: all, currencyExponent: 2).map(\.id), ["quran-wird"])
        // A plain search offers nothing: a habit, a book or a merchant name without an amount stays a search.
        for text in ["الماء", "الأيام", "قهوة", "سطور الكتاب"] {
            XCTAssertTrue(MadarSearchCommands.commands(for: text, rooms: all, currencyExponent: 2).isEmpty, text)
        }
    }

    func testAHiddenRoomOffersNoCommandAndNoExample() {
        let rooms: Set<MadarSearchHit.Room> = [.habits, .mihbara]
        XCTAssertTrue(MadarSearchCommands.commands(for: "قهوة ١٥", rooms: rooms, currencyExponent: 2).isEmpty)
        XCTAssertTrue(MadarSearchCommands.commands(for: "سطر: يوم", rooms: rooms, currencyExponent: 2).isEmpty)
        XCTAssertTrue(MadarSearchCommands.commands(for: "ورد", rooms: rooms, currencyExponent: 2).isEmpty)
        XCTAssertTrue(MadarSearchCommands.examples(rooms: rooms).isEmpty)
        XCTAssertTrue(MadarSearchCommands.commands(for: "قهوة ١٥", rooms: all, currencyExponent: nil).isEmpty)
    }

    func testTravelSearchFindsCountryAndOpensTheStoredTripDay() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Toronto"))
        let day = try GregorianDay("2026-10-17")
        let first = Trip(); first.city = "لندن"; first.country = "GB"; first.start = day.date(in: zone); first.tzID = "Europe/London"
        let second = Trip(); second.city = "لندن"; second.country = "CA"; second.start = day.adding(days: 2).date(in: zone); second.tzID = "America/Toronto"; second.journeyID = first.id
        let declined = Trip(); declined.city = "تورنتو"; declined.country = "CA"; declined.start = day.date(in: zone); declined.tzID = "America/Toronto"; declined.dismissed = true

        let hits = MadarSearch.tripHits("كندا", from: [first, second, declined])

        XCTAssertEqual(hits.map(\.id), ["trip-" + second.id.uuidString])
        XCTAssertEqual(hits.first?.room, .travel)
        XCTAssertEqual(hits.first?.title, "لندن، كندا")
        XCTAssertEqual(hits.first?.day, day.adding(days: 2))
        XCTAssertEqual(hits.first?.url.absoluteString, "madar://bahw/trip/\(second.id.uuidString)")
        XCTAssertTrue(hits.first?.detail.contains("لندن، المملكة المتحدة ← لندن، كندا") == true)
    }

    @MainActor func testTravelSearchDoesNotReadHiddenMoney() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MadarTravelSearch-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let context = ModelContext(container), now = Date()
        let trip = Trip(); trip.city = "القاهرة"; trip.country = "EG"; trip.lat = 30.0444; trip.lon = 31.2357
        trip.tzID = "Africa/Cairo"; trip.start = now.addingTimeInterval(-3_600); context.insert(trip)
        let riyadh = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let movement = MoneyTransaction(); movement.merchant = "القاهرة"; movement.dayKey = GregorianDay.containing(now, in: riyadh).description
        movement.eventAt = now; movement.tzID = "Asia/Riyadh"; context.insert(movement)
        try context.save()

        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let result = await MadarSearch(session: app).search(for: "القاهرة", attempt: 1, enabledRooms: [.travel])

        XCTAssertEqual(result.hits.map(\.room), [.travel])
        XCTAssertEqual(result.hits.map(\.title), ["القاهرة"])
    }

    @MainActor func testTravelDeepLinkIsRejectedWhenUpcomingSectionIsHidden() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MadarHiddenTravelRoute-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let context = ModelContext(container), now = Date()
        let trip = Trip(); trip.city = "القاهرة"; trip.country = "EG"; trip.lat = 30.0444; trip.lon = 31.2357
        trip.tzID = "Africa/Cairo"; trip.start = now.addingTimeInterval(-3_600); context.insert(trip)
        try context.save()

        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        guard case .object(var layout) = app.values["bahw.layout"] else { return XCTFail("The lobby layout must be loaded") }
        layout["hidden"] = .array([.string("upcoming")])
        try await app.applySettingsAndWait(["bahw.layout": .object(layout)])
        XCTAssertFalse(app.roomEnabled(.upcoming))

        app.bahwTripRouteID = UUID()
        app.open(try XCTUnwrap(URL(string: "madar://bahw/trip/\(trip.id.uuidString)")))
        XCTAssertNotNil(app.errorMessage)
        XCTAssertNil(app.bahwTripRouteID)
        XCTAssertNil(try BahwTravelModel().routeSheet(for: trip.id, in: app))
    }
}
