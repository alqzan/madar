import XCTest
import SwiftData
import MadarCore
import MadarData
@testable import Madar
@MainActor final class DiaryTravelIntegrationTests:XCTestCase {
    func testMonthTravelKeepsAnArrivalAndReturnInTheirOwnMonths() throws {
        let tripID = UUID(), arrival = try GregorianDay("2026-10-31"), departure = try GregorianDay("2026-11-01")
        let stamp = DiaryTravelStamp(id: tripID, city: "الدوحة", arrival: arrival, departure: departure)
        let october = try GregorianDay("2026-10-01")...GregorianDay("2026-10-31")
        let november = try GregorianDay("2026-11-01")...GregorianDay("2026-11-30")

        let octoberEvents = bahwMonthTravelEvents([stamp], in: october)
        let novemberEvents = bahwMonthTravelEvents([stamp], in: november)
        XCTAssertEqual(octoberEvents.map(\.tripID), [tripID])
        XCTAssertEqual(novemberEvents.map(\.tripID), [tripID])
        XCTAssertEqual(octoberEvents.map(\.day), [arrival])
        XCTAssertEqual(octoberEvents.map(\.title), ["وصلت إلى الدوحة"])
        XCTAssertEqual(novemberEvents.map(\.day), [departure])
        XCTAssertEqual(novemberEvents.map(\.title), ["عدت من الدوحة"])
    }

    func testMonthKeepsMatchingPersonalDayAndHidesDuplicateTravelEvent() throws {
        let arrival = try GregorianDay("2026-10-31"), departure = try GregorianDay("2026-11-01")
        let stamp = DiaryTravelStamp(id: UUID(), city: "الدوحة", arrival: arrival, departure: departure)
        let range = arrival...departure
        let personalDay = BahwMonthEventMatch(day: arrival, title: "وصلت إلى الدوحة")

        let events = bahwMonthTravelEvents([stamp], in: range, excluding: [personalDay])

        XCTAssertEqual(events.map(\.day), [departure])
        XCTAssertEqual(events.map(\.title), ["عدت من الدوحة"])
    }

    func testTripDetailsSummarySeparatesJourneyActivityFromExplicitMoneyLinks() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "TripDetails-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let context = ModelContext(container)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let firstEnd = start.addingTimeInterval(6 * 3600)
        let end = start.addingTimeInterval(12 * 3600)
        let firstID = UUID(), secondID = UUID()

        let first = Trip(); first.id = firstID; first.city = "إسطنبول"; first.country = "TR"
        first.lat = 41.0082; first.lon = 28.9784; first.tzID = "Europe/Istanbul"; first.start = start; first.end = firstEnd
        let second = Trip(); second.id = secondID; second.journeyID = firstID; second.city = "باريس"; second.country = "FR"
        second.lat = 48.8566; second.lon = 2.3522; second.tzID = "Europe/Paris"; second.start = firstEnd; second.end = end
        context.insert(first); context.insert(second)

        func addEntry(at instant: Date, text: String = "سطر تجريبي", deleted: Bool = false, merged: Bool = false) {
            let row = Entry(); row.eventAt = instant; row.text = text
            if deleted { row.deletedAt = instant }
            if merged { row.mergedInto = UUID() }
            context.insert(row)
        }
        addEntry(at: start)
        addEntry(at: start.addingTimeInterval(-1))
        addEntry(at: end)
        addEntry(at: start.addingTimeInterval(2 * 3600), deleted: true)
        addEntry(at: start.addingTimeInterval(3 * 3600), merged: true)
        let photo = Media(); photo.kind = "photo"; photo.contentType = "image/jpeg"; context.insert(photo)
        let mediaOnlyEntry = Entry(); mediaOnlyEntry.eventAt = start.addingTimeInterval(4 * 3600); mediaOnlyEntry.text = ""
        mediaOnlyEntry.attachmentMediaIDs = [photo.id]; context.insert(mediaOnlyEntry)

        func addReading(at instant: Date, ending endDate: Date? = nil, deleted: Bool = false, merged: Bool = false) {
            let row = ReadingSession(); row.start = instant; row.end = endDate
            if deleted { row.deletedAt = instant }
            if merged { row.mergedInto = UUID() }
            context.insert(row)
        }
        addReading(at: start.addingTimeInterval(20), ending: end.addingTimeInterval(3600))
        addReading(at: start.addingTimeInterval(-3600), ending: start.addingTimeInterval(3600))
        addReading(at: end)
        addReading(at: start.addingTimeInterval(30), deleted: true)
        addReading(at: start.addingTimeInterval(40), merged: true)

        func addHabit(at instant: Date, deleted: Bool = false, merged: Bool = false) {
            let row = HabitLog(); row.eventAt = instant
            if deleted { row.deletedAt = instant }
            if merged { row.mergedInto = UUID() }
            context.insert(row)
        }
        addHabit(at: start.addingTimeInterval(50))
        addHabit(at: end)
        addHabit(at: start.addingTimeInterval(60), deleted: true)
        addHabit(at: start.addingTimeInterval(70), merged: true)

        func addMoney(at instant: Date, tripID: UUID?, reviewState: String = "ok", deleted: Bool = false, merged: Bool = false) {
            let row = MoneyTransaction(); row.eventAt = instant; row.tripID = tripID; row.reviewState = reviewState
            if deleted { row.deletedAt = instant }
            if merged { row.mergedInto = UUID() }
            context.insert(row)
        }
        addMoney(at: start.addingTimeInterval(2 * 3600), tripID: firstID)
        addMoney(at: start.addingTimeInterval(3 * 3600), tripID: nil)
        addMoney(at: end, tripID: secondID)
        addMoney(at: start.addingTimeInterval(-1), tripID: firstID)
        addMoney(at: start.addingTimeInterval(4 * 3600), tripID: secondID, deleted: true)
        addMoney(at: start.addingTimeInterval(5 * 3600), tripID: firstID, merged: true)
        addMoney(at: start.addingTimeInterval(6 * 3600), tripID: secondID, reviewState: "needsLook")
        addMoney(at: end.addingTimeInterval(1), tripID: firstID, reviewState: "possibleDuplicate")
        try context.save()

        let snapshot = try await Task.detached {
            try BahwTripDetailsReader.read(container: container, selectedTripID: secondID, asOf: end, includeMoney: true)
        }.value
        XCTAssertEqual(snapshot.mapStops.count, 2)
        XCTAssertEqual(snapshot.activity.diaryEntries, 2, "An attached media-only entry is still one diary entry.")
        XCTAssertEqual(snapshot.activity.readingSessions, 1)
        XCTAssertEqual(snapshot.activity.habitLogs, 1)
        XCTAssertEqual(snapshot.activity.moneyTransactions, 2)
        XCTAssertEqual(snapshot.activity.explicitlyLinkedMoneyTransactions, 3)
        XCTAssertEqual(BahwTripActivityQuantity.label(101, one: "سطر واحد", two: "سطران", few: "أسطر", many: "سطرًا"), "١٠١ سطرًا")
        XCTAssertEqual(BahwTripActivityQuantity.label(102, one: "سطر واحد", two: "سطران", few: "أسطر", many: "سطرًا"), "١٠٢ سطرًا")

        let hiddenSnapshot = try await Task.detached {
            try BahwTripDetailsReader.read(container: container, selectedTripID: secondID, asOf: end, includeMoney: false)
        }.value
        XCTAssertNil(hiddenSnapshot.activity.moneyTransactions)
        XCTAssertNil(hiddenSnapshot.activity.explicitlyLinkedMoneyTransactions)
    }

    // §10: a write inside [trip.start, trip.end) is stamped in the trip zone; at or after end it is home again.
    // The diary never creates or edits the Trip; it only reads it.
    func testTripZoneStampsWritesAndDiaryReadsTheSharedTrip() async throws {
        let root=FileManager.default.temporaryDirectory.appending(path:"DiaryTravel-\(UUID())");defer{try? FileManager.default.removeItem(at:root)}
        let container=try MadarContainerFactory.makeLocal(at:root.appending(path:"Data")),app=try AppSession(container:container,groupDirectory:root)
        app.authorizeProtectedData();try await app.applySettingsAndWait(["core.dayStart":.string("midnight")])
        // Arrive one minute after Tokyo midnight so the stored arrival day is today's Tokyo day whatever the wall clock.
        let tokyo=TimeZone(identifier:"Asia/Tokyo")!,context=ModelContext(container),start=GregorianDay.containing(Date(),in:tokyo).date(in:tokyo).addingTimeInterval(60)
        let trip=Trip();trip.city="طوكيو";trip.lat=35.6762;trip.lon=139.6503;trip.tzID="Asia/Tokyo";trip.mode="manual";trip.start=start;context.insert(trip);try context.save()
        let service=AppDiaryService(app:app,clock:{Date()})
        try await app.executeDiaryCommand("diary.appendLine",payload:["text":.string("كتبت من طوكيو"),"day":.string("today")])
        let page=try XCTUnwrap(try service.travel(try service.currentDay()))
        XCTAssertEqual(page.city,"طوكيو");XCTAssertEqual(page.number,1);XCTAssertTrue(page.current);XCTAssertFalse(page.returned)
        XCTAssertEqual(page.homeName,"الرياض");XCTAssertEqual(Double(page.kilometres),8_650,accuracy:150)
        let fresh=ModelContext(container)
        XCTAssertEqual(try fresh.fetch(FetchDescriptor<Entry>()).first{$0.text=="كتبت من طوكيو"}?.tzID,"Asia/Tokyo")
        let row=try XCTUnwrap(try fresh.fetch(FetchDescriptor<Trip>()).first);row.end=Date().addingTimeInterval(-1);try fresh.save()
        try await app.executeDiaryCommand("diary.appendLine",payload:["text":.string("رجعت"),"day":.string("today")])
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<Entry>()).first{$0.text=="رجعت"}?.tzID,"Asia/Riyadh")
        XCTAssertEqual(try service.travelStamps().map(\.city),["طوكيو"]);XCTAssertNotNil(try service.travelStamps().first?.departure)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<Trip>()),1)
    }

    func testDiaryDayUsesTheActiveTripMethodAtFajr() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryTripMethod-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-20T04:08:00+00:00"))
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let context = ModelContext(container), settings = try SettingsStore(context: context)
        try settings.prepare(.string("fajr"), for: "core.dayStart", now: instant)
        try settings.prepare(.string("mwl"), for: "salah.method", now: instant)
        try settings.prepare(.string("egyptian"), for: "salah.tripMethod", now: instant)
        try settings.prepare(.string("twilightAngle"), for: "salah.highLatitudeRule", now: instant)
        let trip = Trip()
        trip.city = "لندن"; trip.lat = 51.5074; trip.lon = -0.1278; trip.tzID = "Europe/London"
        trip.mode = "manual"; trip.start = instant.addingTimeInterval(-3600)
        context.insert(trip); try context.save()

        let app = try AppSession(container: container, groupDirectory: root)
        let service = AppDiaryService(app: app, clock: { instant })
        let expected = try GregorianDay("2026-03-20")
        XCTAssertEqual(try service.diaryDay(), expected)
        XCTAssertEqual(AppBahwService(session: app, evaluationDate: instant).today, expected)
    }

    func testOpenTripCalendarIncludesArrivalDayInDestinationDayBoundary() async throws {
        let root=FileManager.default.temporaryDirectory.appending(path:"DiaryTravelDays-\(UUID())");defer{try? FileManager.default.removeItem(at:root)}
        let instant=ISO8601DateFormatter().date(from:"2026-10-15T20:30:00Z")!,arrival=try GregorianDay("2026-10-16")
        let container=try MadarContainerFactory.makeLocal(at:root.appending(path:"Data")),context=ModelContext(container)
        let settings=try SettingsStore(context:context);try settings.prepare(.string("fajr"),for:"core.dayStart",now:instant)
        let trip=Trip();trip.city="طوكيو";trip.lat=35.6762;trip.lon=139.6503;trip.tzID="Asia/Tokyo";trip.mode="manual";trip.start=instant
        context.insert(trip);try context.save()
        let app=try AppSession(container:container,groupDirectory:root);app.authorizeProtectedData()
        let service=AppDiaryService(app:app,clock:{instant})

        XCTAssertEqual(try service.currentDay(),arrival)
        XCTAssertEqual(try service.travelDays(),[arrival])
    }

    func testDiaryEntryKeepsItsTripTimeZoneInTheDayReadModel() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryTripClock-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let instant = Date()
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let context = ModelContext(container), settings = try SettingsStore(context: context)
        try settings.prepare(.string("midnight"), for: "core.dayStart", now: instant)
        let trip = Trip()
        trip.city = "لندن"; trip.lat = 51.5074; trip.lon = -0.1278; trip.tzID = "Europe/London"
        trip.mode = "manual"; trip.start = instant.addingTimeInterval(-60 * 60); trip.end = instant.addingTimeInterval(60 * 60)
        context.insert(trip); try context.save()

        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let service = AppDiaryService(app: app)
        try await app.executeDiaryCommand("diary.appendLine", payload: ["text": .string("سطر وقت الرحلة"), "day": .string("today")])
        let day = try service.currentDay()
        let line = try XCTUnwrap(try service.day(day).lines.first { $0.text == "سطر وقت الرحلة" })
        XCTAssertEqual(line.tzID, "Europe/London")
        let travelClock = service.time(line.at, zone: line.tzID)
        XCTAssertNotEqual(travelClock, service.time(line.at, zone: "Asia/Riyadh"))
        let lobby = AppBahwService(session: app, evaluationDate: app.prayerNow())
        let diary = try XCTUnwrap(lobby.diary())
        XCTAssertEqual(diary.lastTZID, "Europe/London")
        XCTAssertEqual(lobby.time(try XCTUnwrap(diary.last), zone: diary.lastTZID), travelClock)
    }

    func testLobbyDiarySummaryMatchesVisibleDayLinesAndReadsOnlyItsPhoto() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryLobbySummary-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let instant = ISO8601DateFormatter().date(from: "2026-11-07T10:00:00Z")!
        let day = try GregorianDay("2026-11-07"), otherDay = try GregorianDay("2026-11-08")
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let context = ModelContext(container), settings = try SettingsStore(context: context)
        try settings.prepare(.bool(true), for: "notes.showPhoto", now: instant)

        func entry(_ ink: String, _ date: Date, dayKey: GregorianDay, text: String) -> Entry {
            let row = Entry(); row.dayKey = dayKey.description; row.eventAt = date; row.tzID = "Europe/London"
            row.ink = ink; row.text = text; row.createdAt = instant; row.updatedAt = date; return row
        }
        let original = entry("normal", instant, dayKey: day, text: "قبل التعديل")
        original.source = "native"; context.insert(original)
        let revision = entry("normal", instant.addingTimeInterval(600), dayKey: day, text: "بعد التعديل")
        revision.source = "revision"; revision.sourceID = original.id.uuidString; context.insert(revision)
        context.insert(entry("late", instant.addingTimeInterval(1_200), dayKey: day, text: "متأخر"))
        context.insert(entry("ghad", instant.addingTimeInterval(3_600), dayKey: day, text: "غد"))
        context.insert(entry("normal", instant.addingTimeInterval(7_200), dayKey: otherDay, text: "يوم آخر"))

        let targetedMargin = MarginNote(); targetedMargin.targetDayKey = day.description; targetedMargin.writtenDayKey = otherDay.description
        targetedMargin.text = "هامش مستهدف"; targetedMargin.writtenAt = instant.addingTimeInterval(1_800)
        targetedMargin.tzID = "Europe/London"; context.insert(targetedMargin)
        let writtenMargin = MarginNote(); writtenMargin.targetDayKey = otherDay.description; writtenMargin.writtenDayKey = day.description
        writtenMargin.text = "هامش مكتوب"; writtenMargin.writtenAt = instant.addingTimeInterval(2_400)
        writtenMargin.tzID = "Europe/London"; context.insert(writtenMargin)
        let unrelatedMargin = MarginNote(); unrelatedMargin.targetDayKey = otherDay.description; unrelatedMargin.writtenDayKey = otherDay.description
        unrelatedMargin.text = "هامش يوم آخر"; unrelatedMargin.writtenAt = instant.addingTimeInterval(4_800); context.insert(unrelatedMargin)

        let photoBytes = Data([0x89, 0x50, 0x4E, 0x47])
        let media = Media(); media.kind = "photo"; media.contentType = "image/png"; media.data = photoBytes; context.insert(media)
        let page = DayPage(); page.dayKey = day.description; page.photoMediaID = media.id; page.updatedAt = instant; context.insert(page)
        try context.save()

        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let service = AppDiaryService(app: app), summary = try service.lobbySummary(day)
        let visible = try service.day(day).lines.filter { ["normal", "late", "margin"].contains($0.kind) }
        let latest = visible.max { $0.at < $1.at }
        XCTAssertEqual(summary.count, 4)
        XCTAssertEqual(summary.count, visible.count)
        XCTAssertEqual(summary.last, instant.addingTimeInterval(2_400))
        XCTAssertEqual(summary.last, latest?.at)
        XCTAssertEqual(summary.lastTZID, "Europe/London")
        XCTAssertEqual(summary.lastTZID, latest?.tzID)
        XCTAssertEqual(summary.photo, photoBytes)
    }

    func testLobbyReadCachesAreIsolatedAndDiaryHonorsProtectedReads() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "LobbyDiaryCache-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-07T10:00:00Z"))
        let day = try GregorianDay("2026-11-07")

        func store(_ name: String, text: String, city: String) throws -> AppSession {
            let directory = root.appending(path: name)
            let container = try MadarContainerFactory.makeLocal(at: directory)
            let context = ModelContext(container)
            let row = Entry()
            row.dayKey = day.description
            row.text = text
            row.ink = "normal"
            row.source = "native"
            row.eventAt = instant
            context.insert(row)
            let trip = Trip()
            trip.city = city
            trip.tzID = "Asia/Riyadh"
            trip.lat = 21.5
            trip.lon = 39.2
            trip.start = instant.addingTimeInterval(-3_600)
            context.insert(trip)
            try context.save()
            return try AppSession(container: container, groupDirectory: directory)
        }

        let first = try store("first", text: "السطر الأول", city: "جدة")
        let second = try store("second", text: "السطر الثاني", city: "مكة المكرمة")
        let firstLobby = AppBahwService(session: first, evaluationDate: instant)
        let secondLobby = AppBahwService(session: second, evaluationDate: instant)
        XCTAssertEqual(firstLobby.today, secondLobby.today)
        XCTAssertEqual(first.storeGeneration, second.storeGeneration)
        first.authorizeProtectedData()
        XCTAssertEqual(firstLobby.diary()?.lastText, "السطر الأول")
        XCTAssertNil(secondLobby.diary())
        second.authorizeProtectedData()
        XCTAssertEqual(secondLobby.diary()?.lastText, "السطر الثاني")
        XCTAssertEqual(firstLobby.automaticUpcoming().first { $0.id.hasPrefix("auto-trip-") }?.title, "في جدة")
        XCTAssertEqual(secondLobby.automaticUpcoming().first { $0.id.hasPrefix("auto-trip-") }?.title, "في مكة المكرمة")
        first.redactProtectedData()
        XCTAssertNil(firstLobby.diary())
        XCTAssertEqual(secondLobby.diary()?.lastText, "السطر الثاني")
    }
}
