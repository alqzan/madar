import XCTest
import SwiftData
import MadarCore
import MadarData
import MadarCommands
import CryptoKit
import CoreSpotlight
import UIKit
@testable import Madar

@MainActor private final class SpotlightIndexProbe {
    private(set) var calls: [Bool] = []
    private(set) var indexedBookIDs: [[UUID]] = []
    private(set) var indexed = false
    private var enableStarted = false
    private var disableStarted = false
    private var holdNextEnable = false
    private var holdNextDisable = false
    private var startWaiter: CheckedContinuation<Void, Never>?
    private var disableWaiter: CheckedContinuation<Void, Never>?
    private var enableContinuation: CheckedContinuation<Void, Never>?
    private var disableContinuation: CheckedContinuation<Void, Never>?

    func apply(enabled: Bool, records: [AppSpotlightBookRecord]) async {
        calls.append(enabled)
        indexedBookIDs.append(enabled ? records.map(\.id) : [])
        if enabled {
            enableStarted = true
            startWaiter?.resume()
            startWaiter = nil
            if holdNextEnable {
                holdNextEnable = false
                await withCheckedContinuation { enableContinuation = $0 }
            }
            indexed = true
        } else {
            disableStarted = true
            disableWaiter?.resume()
            disableWaiter = nil
            if holdNextDisable {
                holdNextDisable = false
                await withCheckedContinuation { disableContinuation = $0 }
            }
            indexed = false
        }
    }

    func holdEnable() { holdNextEnable = true }

    func holdDisable() { holdNextDisable = true }

    func waitForEnableStart() async {
        guard !enableStarted else { return }
        await withCheckedContinuation { startWaiter = $0 }
    }

    func waitForDisableStart() async {
        guard !disableStarted else { return }
        await withCheckedContinuation { disableWaiter = $0 }
    }

    func finishEnable() {
        enableContinuation?.resume()
        enableContinuation = nil
    }

    func finishDisable() {
        disableContinuation?.resume()
        disableContinuation = nil
    }
}

@MainActor final class MihbaraHomeIntegrationTests: XCTestCase {
    func testLibraryTextSearchKeepsMatchesAndReportsIncompleteFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraTextSearch-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root)
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let context = ModelContext(container)
        let bounds = CGRect(x: 0, y: 0, width: 300, height: 400)
        let pdf = UIGraphicsPDFRenderer(bounds: bounds).pdfData { page in
            page.beginPage()
            ("A search term in a readable book." as NSString).draw(
                at: CGPoint(x: 24, y: 32), withAttributes: [.font: UIFont.systemFont(ofSize: 14)]
            )
        }

        func addFile(_ title: String, data: Data?) -> UUID {
            let book = Book()
            book.title = title
            book.kind = "file"
            book.format = "pdf"
            if let data {
                let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                let media = Media()
                media.kind = "doc"; media.contentType = "com.adobe.pdf"; media.state = "ok"
                media.data = data; media.sizeBytes = data.count; media.sha256 = hash
                context.insert(media)
                book.mediaID = media.id
                book.fileHash = hash
            }
            context.insert(book)
            return book.id
        }
        let intact = addFile("كتاب صالح", data: pdf)
        let absent = addFile("كتاب بلا ملف", data: nil)
        let corrupt = addFile("كتاب تالف", data: Data("Not a PDF".utf8))
        try context.save()

        let service = AppMihbaraService(app: app)
        let books = try service.load().books
        var progress: [Int] = []
        let result = try await MihbaraLibrarySearch.search("search term", in: books, service: service) { progress.append($0) }
        XCTAssertEqual(result.hits.map(\.bookID), [intact])
        XCTAssertEqual(result.hits.first?.pdfPage, 0)
        XCTAssertEqual(Set(result.incompleteBooks.map(\.id)), [absent, corrupt])
        XCTAssertEqual(result.completedBooks, 1)
        XCTAssertEqual(progress, [1, 2, 3])

        let noMatch = try await MihbaraLibrarySearch.search("missing term", in: books, service: service) { _ in }
        XCTAssertTrue(noMatch.hits.isEmpty)
        XCTAssertEqual(noMatch.completedBooks, 1)
        XCTAssertEqual(Set(noMatch.incompleteBooks.map(\.id)), [absent, corrupt])
    }

    func testCancellingEPUBLinkScanAlsoCancelsItsDetachedWorker() async {
        let worker = Task.detached(priority: .utility) { () throws -> String? in
            try await Task.sleep(for: .seconds(30))
            return "should not finish"
        }
        let caller = Task { try await MihbaraEPUBLinkScanWorker.value(of: worker) }
        caller.cancel()

        do {
            _ = try await caller.value
            XCTFail("A canceled shelf read must not await the detached EPUB scan")
        } catch is CancellationError {
            XCTAssertTrue(worker.isCancelled)
        } catch {
            XCTFail("Unexpected scan cancellation error: \(error)")
        }
    }

    func testRoutedPDFLocatorIsBoundToTheExactFile() {
        let locator = #"{"fileHash":"file-a","pdfPageIndex":4}"#
        XCTAssertEqual(MihbaraPDFLocator.pageIndex(locatorJSON: locator, fileHash: "file-a"), 4)
        XCTAssertNil(MihbaraPDFLocator.pageIndex(locatorJSON: locator, fileHash: "file-b"))
        XCTAssertNil(MihbaraPDFLocator.pageIndex(locatorJSON: #"{"fileHash":"file-a","pdfPageIndex":1.5}"#, fileHash: "file-a"))
    }

    func testTurathDownloadStopsAtTheActualByteLimit() async throws {
        let withinLimit = AsyncThrowingStream<UInt8, Error>(bufferingPolicy: .unbounded) { continuation in
            let bytes: [UInt8] = [1, 2, 3, 4]
            for byte in bytes { continuation.yield(byte) }
            continuation.finish()
        }
        let collected = try await MihbaraTurathSource.boundedData(withinLimit, maximumBytes: 4)
        XCTAssertEqual(collected, Data([1, 2, 3, 4]))

        let exceedsLimit = AsyncThrowingStream<UInt8, Error>(bufferingPolicy: .unbounded) { continuation in
            let bytes: [UInt8] = [1, 2, 3, 4, 5]
            for byte in bytes { continuation.yield(byte) }
            continuation.finish()
        }
        do {
            _ = try await MihbaraTurathSource.boundedData(exceedsLimit, maximumBytes: 4)
            XCTFail("An actual response larger than the cap must stop during streaming.")
        } catch let error as TurathError {
            XCTAssertEqual(error, .tooLarge)
        }
    }
    /// D1: chunked gathering keeps every byte in order across chunk boundaries (the EPUB builder gets the same input), keeps the exact cap,
    /// and the download folder sweep removes only files older than a day.
    func testTurathChunkedDownloadKeepsEveryByteAndOldDownloadsAreSwept() async throws {
        let original = (0..<200_003).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }
        let stream = AsyncThrowingStream<UInt8, Error>(bufferingPolicy: .unbounded) { continuation in
            for byte in original { continuation.yield(byte) }
            continuation.finish()
        }
        let collected = try await MihbaraTurathSource.boundedData(stream, maximumBytes: original.count)
        XCTAssertEqual(collected, Data(original))
        let over = AsyncThrowingStream<UInt8, Error>(bufferingPolicy: .unbounded) { continuation in
            for byte in original { continuation.yield(byte) }
            continuation.finish()
        }
        do { _ = try await MihbaraTurathSource.boundedData(over, maximumBytes: original.count - 1); XCTFail("One byte over the cap must stop") }
        catch let error as TurathError { XCTAssertEqual(error, .tooLarge) }

        let folder = FileManager.default.temporaryDirectory.appending(path: "TurathSweep-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appending(path: "old.epub"), fresh = folder.appending(path: "fresh.epub")
        try Data([1]).write(to: old); try Data([2]).write(to: fresh)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-2 * 86_400)], ofItemAtPath: old.path)
        MihbaraTurathSource.sweepDownloads(in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path))
    }
    func testPageFootnotesKeepContinuationLinesAndLongSourceText() throws {
        let note = try XCTUnwrap(MihbaraFootnote(html: "<aside><p>١ الحاشية الأولى.</p><p>سطر مكمل للحاشية.</p><a role=\"doc-backlink\" href=\"#page-ref\">عودة</a></aside>", referrer: "حواشي الصفحة"))
        XCTAssertEqual(note.number, "حواشي الصفحة")
        XCTAssertEqual(note.text, "١ الحاشية الأولى.\nسطر مكمل للحاشية.")
        let long = try XCTUnwrap(MihbaraFootnote(html: "<p>" + String(repeating: "نص حاشية طويل. ", count: 400) + "خاتمة الحاشية المحفوظة.</p>", referrer: "حواشي الصفحة"))
        XCTAssertTrue(long.text.hasSuffix("خاتمة الحاشية المحفوظة."), "The note card must not silently cut off the end of a source note")
    }

    func testPinnedMatnAndRealFajrGateThenExplicitWirdAndUndo() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraHome-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), app = try AppSession(container: container, groupDirectory: root); app.authorizeProtectedData()
        try await app.applySettingsAndWait(["core.dayStart": .string("midnight")])
        let service = AppMihbaraService(app: app), catalog = try MihbaraCollection.load()
        XCTAssertEqual(catalog.hadiths.count, 42); XCTAssertEqual(catalog.hadiths[12].number, 13)
        XCTAssertTrue(catalog.hadiths[18].text.contains("واعلم أن الأمة")); XCTAssertTrue(catalog.hadiths[26].text.contains("وابصة"))
        let url = try XCTUnwrap(Bundle.main.url(forResource: "nawawi40", withExtension: "json"))
        XCTAssertEqual(SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined(), "0927a9cd7c6a567cdef6507b5648e90b372151648add62a00a8122bc78065abe")
        let beforeFajr = ISO8601DateFormatter().date(from: "2026-10-17T03:00:00+03:00")!, afterFajr = ISO8601DateFormatter().date(from: "2026-10-17T12:00:00+03:00")!
        XCTAssertFalse(try service.load(at: beforeFajr).opensAfterFajr); XCTAssertTrue(try service.load(at: afterFajr).opensAfterFajr)
        let today = try service.load().day
        try await app.executeBookCommand("hadith.mark", payload: ["number":.number(1),"edition":.string(catalog.editionID),"understood":.bool(true),"day":.string(today.description)])
        XCTAssertTrue(try service.load().todayHadiths.isEmpty); XCTAssertEqual(try service.load().completedToday, 1)
        let token = try XCTUnwrap(app.undoToken)
        let adapter = DurableCommandAdapter(container: container, lockDirectory: root, generationProvider: { try app.pendingInbox.currentGeneration()?.generationID })
        let result = try await CommandBus(adapter: adapter).execute(.init(name: "system.undo", payload: .object(["undoToken":.string(token.id.uuidString)])))
        XCTAssertEqual(result.status, .applied, result.reason ?? ""); XCTAssertEqual(try service.load().todayHadiths.first?.number, 1)
    }

    func testHadithGateUsesTheActiveTripFajr() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraTripFajr-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        try await app.applySettingsAndWait(["core.dayStart": .string("midnight"), "salah.method": .string("mwl"),
                                            "salah.tripMethod": .string("egyptian"), "salah.highLatitudeRule": .string("twilightAngle")])
        let context = ModelContext(container), trip = Trip()
        trip.city = "لندن"; trip.lat = 51.5074; trip.lon = -0.1278; trip.tzID = "Europe/London"
        trip.mode = "manual"; trip.start = ISO8601DateFormatter().date(from: "2026-03-20T02:00:00Z")
        context.insert(trip); try context.save()
        let service = AppMihbaraService(app: app)
        let beforeTripFajr = ISO8601DateFormatter().date(from: "2026-03-20T03:00:00Z")!
        let afterTripFajr = ISO8601DateFormatter().date(from: "2026-03-20T04:08:00Z")!
        // Both instants are inside the trip. London MWL is 04:10 ±3 min; the selected Egyptian method opens earlier.
        XCTAssertFalse(try service.load(at: beforeTripFajr).opensAfterFajr)
        XCTAssertTrue(try service.load(at: afterTripFajr).opensAfterFajr)
    }

    func testOffMainShelfReadDiscoversColdConvertedEPUBLinksAndCachesPlainEPUB() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraColdEPUBLinks-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root)
        let context = ModelContext(container)
        func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        func insertFile(title: String, format: String, contentType: String, bytes: Data) -> UUID {
            let media = Media(); media.kind = "doc"; media.contentType = contentType
            media.data = bytes; media.sizeBytes = bytes.count; media.sha256 = hash(bytes)
            context.insert(media)
            let book = Book(); book.title = title; book.kind = "file"; book.format = format
            book.mediaID = media.id; book.fileHash = media.sha256; book.shelf = "reading"
            context.insert(book)
            return book.id
        }

        let pdfBytes = Data("synthetic source PDF".utf8)
        let pdfHash = hash(pdfBytes)
        let pdfID = insertFile(title: "الأصل", format: "pdf", contentType: "com.adobe.pdf", bytes: pdfBytes)
        let convertedEPUB = Data("EPUB fixture urn:madar:pdf:\(pdfHash) end".utf8)
        let convertedID = insertFile(title: "نسخة منسابة", format: "epub", contentType: "org.idpf.epub-container", bytes: convertedEPUB)
        let ordinaryEPUB = Data("ordinary EPUB fixture".utf8)
        let ordinaryID = insertFile(title: "كتاب عادي", format: "epub", contentType: "org.idpf.epub-container", bytes: ordinaryEPUB)
        try context.save()

        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        MihbaraConversions.save([:], app: app)
        let service = AppMihbaraService(app: app)
        let instant = ISO8601DateFormatter().date(from: "2026-11-08T12:00:00+03:00")!

        let reading = try await service.loadOffMain(at: instant)
        XCTAssertEqual(Set(reading.originals.map(\.id)), [pdfID])
        XCTAssertEqual(Set(reading.books.map(\.id)), [convertedID, ordinaryID])
        let cached = MihbaraConversions.links(app)
        XCTAssertEqual(cached[hash(convertedEPUB)], pdfHash)
        XCTAssertEqual(cached[hash(ordinaryEPUB)], "", "A plain EPUB should keep its empty sentinel to avoid another cold scan.")

        let reloaded = try await service.loadOffMain(at: instant)
        XCTAssertEqual(Set(reloaded.originals.map(\.id)), [pdfID])
        XCTAssertEqual(Set(reloaded.books.map(\.id)), [convertedID, ordinaryID])
    }

    /// Opus review, 28 Nov 2026: each page turn saved its position as an undoable change, which replaced the last real undo
    /// and tapped the finger once per page. A position is neither undone nor felt.
    func testPageTurnKeepsTheLastUndoAndIsNotFelt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraLocatorUndo-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let bytes = Data("synthetic EPUB".utf8)
        let media = Media(); media.kind = "doc"; media.contentType = "org.idpf.epub-container"; media.data = bytes
        media.sizeBytes = bytes.count; media.sha256 = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let book = Book(); book.title = "كتاب اختباري"; book.kind = "file"; book.format = "epub"
        book.mediaID = media.id; book.fileHash = media.sha256; book.shelf = "reading"
        let context = ModelContext(container); context.insert(media); context.insert(book); try context.save()
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        try await app.executeBookCommand("book.moveShelf", payload: ["id": .string(book.id.uuidString), "shelf": .string("want")], undoMessage: "حُفظ في المحبرة")
        let token = try XCTUnwrap(app.undoToken?.id), pulse = app.feelPulse
        let books = app.booksRevision, prayer = app.prayerRevision, habits = app.habitsRevision
        let locator = "{\"href\":\"Text/chapter.xhtml\",\"type\":\"application/xhtml+xml\",\"locations\":{\"position\":2,\"progression\":0.2,\"totalProgression\":0.2}}"
        try await app.executeBookCommand("book.setLocator", payload: ["id": .string(book.id.uuidString), "locator": .string(locator)])
        XCTAssertEqual(app.undoToken?.id, token, "the shelf move stays undoable after a page turn")
        XCTAssertEqual(app.feelPulse, pulse, "a page turn is not felt")
        // Owner 28 Nov 2026 («السرعة والثبات»): a page turn does not make every room read again.
        XCTAssertEqual(app.booksRevision, books); XCTAssertEqual(app.prayerRevision, prayer); XCTAssertEqual(app.habitsRevision, habits)
        XCTAssertNotNil(try ModelContext(container).fetch(FetchDescriptor<Book>()).first?.locatorJSON, "the position itself is saved")
        app.settleReadingPosition()
        XCTAssertGreaterThan(app.booksRevision, books, "closing the reader refreshes the rooms that show reading progress once")
        let settled = app.booksRevision
        app.settleReadingPosition()
        XCTAssertEqual(app.booksRevision, settled, "a second close with no new page does nothing")
    }

    func testReadingSavesRetryAfterStoreMaintenanceEnds() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraMaintenanceRetry-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let bytes = Data("synthetic EPUB".utf8)
        let media = Media(); media.kind = "doc"; media.contentType = "org.idpf.epub-container"; media.data = bytes
        media.sizeBytes = bytes.count; media.sha256 = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let bookID = UUID(), mediaID = media.id
        let book = Book(); book.id = bookID; book.title = "كتاب اختباري"; book.kind = "file"; book.format = "epub"
        book.mediaID = mediaID; book.fileHash = media.sha256; book.shelf = "reading"
        let context = ModelContext(container); context.insert(media); context.insert(book); try context.save()

        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let coordinator = MihbaraReadingSaveCoordinator.forSession(app)
        let start = ISO8601DateFormatter().date(from: "2026-10-26T12:00:00Z")!
        let end = start.addingTimeInterval(120)
        let startText = ISO8601DateFormatter().string(from: start), endText = ISO8601DateFormatter().string(from: end)
        let locator = "{\"href\":\"Text/chapter.xhtml\",\"type\":\"application/xhtml+xml\",\"locations\":{\"position\":2,\"progression\":0.2,\"totalProgression\":0.2}}"
        let sessionID = UUID()
        let sessionPayload: [String:MadarCore.JSONValue] = [
            "id": .string(sessionID.uuidString), "bookID": .string(bookID.uuidString),
            "start": .string(startText), "end": .string(endText), "activeSeconds": .number(61),
            "fromPage": .number(2), "toPage": .number(3), "startLocator": .string(locator), "endLocator": .string(locator),
            "startProgression": .number(0.2), "endProgression": .number(0.3), "pagesCounted": .number(1)
        ]

        try await app.quiesceWriters()
        coordinator.enqueue(sessionID: sessionID, payload: sessionPayload)
        coordinator.enqueueLocatorJSON(locator, bookID: bookID)
        await coordinator.waitForCurrentAttempt()
        XCTAssertTrue(coordinator.hasPending, "The busy store must leave both reading writes queued.")

        app.resumeWriters()
        await coordinator.waitForCurrentAttempt()
        XCTAssertFalse(coordinator.hasPending, "Ending maintenance must retry pending reading writes.")
        XCTAssertNil(app.errorMessage, "A recovered maintenance failure must not leave a stale error on screen.")
        let savedContext = ModelContext(container)
        XCTAssertEqual(try savedContext.fetch(FetchDescriptor<Book>()).first?.locatorJSON, Data(locator.utf8))
        let sessions = try savedContext.fetch(FetchDescriptor<ReadingSession>())
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.id, sessionID)
        XCTAssertEqual(sessions.first?.activeSeconds, 61)
    }

    func testSpotlightBookRecordsContainOnlyLiveTitles() throws {
        let live = Book(); live.id = UUID(); live.title = "كتاب في المحبرة"; live.author = "اسم لا يُفهرس"
        let deleted = Book(); deleted.deletedAt = Date(); deleted.title = "كتاب محذوف"
        let merged = Book(); merged.mergedInto = UUID(); merged.title = "كتاب مدموج"
        let untitled = Book(); untitled.title = "  \n"

        let records = AppSpotlightIndexing.records(from: [live, deleted, merged, untitled])
        XCTAssertEqual(records.map(\.id), [live.id])
        let item = AppSpotlightIndexing.searchableItem(for: try XCTUnwrap(records.first))
        XCTAssertEqual(item.domainIdentifier, AppSpotlightIndexing.bookDomain)
        XCTAssertEqual(item.uniqueIdentifier, live.id.uuidString)
        XCTAssertEqual(item.attributeSet.title, live.title)
        XCTAssertNil(item.attributeSet.contentDescription)
        XCTAssertNil(item.attributeSet.authorNames)
        XCTAssertNil(item.attributeSet.keywords)
        XCTAssertNil(item.attributeSet.textContent)
    }

    /// B2-18: the rarely-changed calendar, prayer-time and search keys share one «متقدم» fold; everyday keys keep their sections.
    /// Batch 3: «وضع الأساسيات» is an additive device setting, off by default, and it does not move any other key into «متقدم».
    func testEssentialsModeIsAnAdditiveDeviceSettingOffByDefault() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "EssentialsMode-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), app = try AppSession(container: container, groupDirectory: root)
        let definition = try XCTUnwrap(app.schema.settings.first { $0.key == "core.essentials" })
        XCTAssertEqual(definition.defaultValue, .bool(false))
        XCTAssertEqual(definition.scope, "device")
        XCTAssertTrue(AppSession.supportedKeys.contains("core.essentials"))
        XCTAssertEqual(sectionFor("core.essentials"), "المظهر")
    }

    func testRarelyChangedSettingsShareOneAdvancedSection() {
        for key in ["core.hijriSource", "core.hijriOffset", "salah.highLatitudeRule", "salah.offsets", "core.spotlightIndex"] {
            XCTAssertEqual(sectionFor(key), "متقدم", key)
        }
        XCTAssertEqual(sectionFor("core.dayStart"), "اليوم والتقويم")
        XCTAssertEqual(sectionFor("core.firstCalendar"), "اليوم والتقويم")
        XCTAssertEqual(sectionFor("salah.method"), "المواقيت")
        XCTAssertEqual(sectionFor("salah.asr"), "المواقيت")
    }

    /// B2-18: the central search also finds the settings a room edits on its own page; every listed key is a real, titled setting
    /// that the central page does not already show.
    func testCentralSearchFindsRoomSettings() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "RoomSettingsSearch-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), app = try AppSession(container: container, groupDirectory: root)
        let definitions = app.schema.settings, supported = Set(AppSession.supportedKeys), known = Set(definitions.map(\.key))
        let retired = [
            "quran.hifzMethod", "quran.reviewMethod", "quran.similarAlert",
            "mal.firstNumber", "mal.curveRange", "mal.logView", "mal.utilizationWarn",
            "notes.suggestLine", "notes.marginAlsoToday",
            "mihbara.hadithCollection", "mihbara.hadithView", "mihbara.readingReminder"
        ]
        XCTAssertTrue(retired.allSatisfy(app.schema.removedKeys.contains))
        for key in retired {
            XCTAssertFalse(known.contains(key), "\(key) must not appear as an active settings row")
            XCTAssertFalse(RoomSettingsIndex.allKeys.contains(key), "\(key) must not appear in room-settings search")
        }
        for key in RoomSettingsIndex.allKeys {
            XCTAssertTrue(known.contains(key), "\(key) is not in the settings schema")
            XCTAssertFalse(supported.contains(key), "\(key) is already on the central page")
            XCTAssertFalse((definitions.first { $0.key == key }?.title ?? "").isEmpty, key)
        }
        XCTAssertEqual(RoomSettingsIndex.allKeys.count, RoomSettingsIndex.keys.values.reduce(0) { $0 + $1.count }, "a key is listed under two rooms")
        XCTAssertTrue(RoomSettingsIndex.hits(in: definitions, query: "", supported: supported).isEmpty)
        let salary = RoomSettingsIndex.hits(in: definitions, query: "يوم الراتب", supported: supported)
        XCTAssertTrue(salary.contains { $0.key == "mal.salaryDay" && $0.place == .money }, salary.map(\.key).joined(separator: ","))
        // The room's name finds all of its settings.
        let diary = RoomSettingsIndex.hits(in: definitions, query: "المذكرات", supported: supported)
        XCTAssertEqual(Set(diary.map(\.key)), Set(RoomSettingsIndex.keys[.diary] ?? []))
        XCTAssertFalse(diary.contains { $0.key == "notes.homeShape" }, "The diary only supports its today-first layout.")
        // A central key is never repeated here.
        XCTAssertFalse(RoomSettingsIndex.hits(in: definitions, query: "core.dayStart", supported: supported).contains { $0.key == "core.dayStart" })
    }

    func testSpotlightSelectionTargetsTheBookRoomWithoutLosingTheRequestedBook() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraSpotlight-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), app = try AppSession(container: container, groupDirectory: root)
        XCTAssertFalse(app.bool("core.spotlightIndex"))
        XCTAssertTrue(AppSession.supportedKeys.contains("core.spotlightIndex"))
        XCTAssertEqual(sectionFor("core.spotlightIndex"), "متقدم")
        let id = UUID(); app.openSpotlightBook(id)
        XCTAssertEqual(app.selectedTab, "mihbara")
        XCTAssertEqual(app.mihbaraBookToOpen, id)
    }

    func testSpotlightIndexIsOptInAndClearsItsDomainWhenDisabled() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraSpotlightIndex-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppSession(container: MadarContainerFactory.makeLocal(at: root), groupDirectory: root)
        XCTAssertFalse(app.bool("core.spotlightIndex"))
        try await app.applySettingsAndWait(["core.spotlightIndex": .bool(true)])
        XCTAssertTrue(app.bool("core.spotlightIndex")); XCTAssertNil(app.errorMessage)
        try await app.applySettingsAndWait(["core.spotlightIndex": .bool(false)])
        XCTAssertFalse(app.bool("core.spotlightIndex")); XCTAssertNil(app.errorMessage)
    }

    func testDeletingBookReconcilesOptedInSpotlightIndex() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraSpotlightDelete-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), context = ModelContext(container)
        let book = Book(); book.title = "كتاب قابل للحذف"; context.insert(book); try context.save()
        let probe = SpotlightIndexProbe()
        let app = try AppSession(
            container: container,
            groupDirectory: root,
            spotlightIndexOperation: { enabled, records in await probe.apply(enabled: enabled, records: records) }
        )
        app.authorizeProtectedData()
        try await app.applySettingsAndWait(["core.spotlightIndex": .bool(true)])
        XCTAssertEqual(probe.indexedBookIDs.last, [book.id])

        try await app.executeBookCommand("book.delete", payload: ["id": .string(book.id.uuidString)])

        XCTAssertEqual(probe.indexedBookIDs.last, [])
        XCTAssertEqual(probe.calls.filter { $0 }.count, 2)
        XCTAssertNil(app.errorMessage)
    }

    func testNonUndoableFileRemovalClearsAnOlderBookUndo() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraFileRemoval-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), context = ModelContext(container)
        let bytes = Data("local PDF fixture".utf8), hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let media = Media(); media.kind = "doc"; media.contentType = "com.adobe.pdf"
        media.data = bytes; media.sizeBytes = bytes.count; media.sha256 = hash; context.insert(media)
        let book = Book(); book.title = "كتاب قابل لإزالة ملفه"; book.kind = "file"; book.format = "pdf"
        book.mediaID = media.id; book.fileHash = hash; context.insert(book); try context.save()
        let app = try AppSession(container: container, groupDirectory: root); app.authorizeProtectedData()

        try await app.executeBookCommand("book.moveShelf", payload: ["id": .string(book.id.uuidString), "shelf": .string("finished")])
        XCTAssertNotNil(app.undoToken)

        try await app.executeBookCommand("book.removeFile", payload: ["id": .string(book.id.uuidString)])

        XCTAssertNil(app.undoToken, "A prior undo must not appear to reverse this final file removal.")
        XCTAssertFalse(app.undoToastVisible)
        let refreshed = try XCTUnwrap(try ModelContext(container).fetch(FetchDescriptor<Media>()).first { $0.id == media.id })
        XCTAssertNil(refreshed.data)
        XCTAssertEqual(refreshed.state, "missing")
        XCTAssertNil(app.errorMessage)
    }

    func testDisablingSpotlightDuringPendingIndexFinishesWithDeletion() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraSpotlightRace-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let probe = SpotlightIndexProbe()
        probe.holdEnable()
        let app = try AppSession(
            container: MadarContainerFactory.makeLocal(at: root),
            groupDirectory: root,
            spotlightIndexOperation: { enabled, records in await probe.apply(enabled: enabled, records: records) }
        )

        let enableTask = Task { try await app.applySettingsAndWait(["core.spotlightIndex": .bool(true)]) }
        await probe.waitForEnableStart()
        let disableTask = Task { try await app.applySettingsAndWait(["core.spotlightIndex": .bool(false)]) }
        for _ in 0..<100 where app.bool("core.spotlightIndex") { await Task.yield() }
        XCTAssertFalse(app.bool("core.spotlightIndex"))
        XCTAssertEqual(probe.calls, [true])

        probe.finishEnable()
        try await enableTask.value
        try await disableTask.value
        XCTAssertEqual(probe.calls, [true, false])
        XCTAssertFalse(probe.indexed)
    }

    func testReenablingSpotlightDuringPendingDeletionRebuildsTheIndex() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraSpotlightReverseRace-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root)
        let book = Book(); book.title = "كتاب محفوظ"
        let context = ModelContext(container); context.insert(book); try context.save()
        let probe = SpotlightIndexProbe()
        let app = try AppSession(
            container: container,
            groupDirectory: root,
            spotlightIndexOperation: { enabled, records in await probe.apply(enabled: enabled, records: records) }
        )
        try await app.applySettingsAndWait(["core.spotlightIndex": .bool(true)])
        XCTAssertTrue(probe.indexed)

        probe.holdDisable()
        let disableTask = Task { try await app.applySettingsAndWait(["core.spotlightIndex": .bool(false)]) }
        await probe.waitForDisableStart()
        let enableTask = Task { try await app.applySettingsAndWait(["core.spotlightIndex": .bool(true)]) }
        for _ in 0..<100 where !app.bool("core.spotlightIndex") { await Task.yield() }
        XCTAssertTrue(app.bool("core.spotlightIndex"))
        XCTAssertEqual(probe.calls, [true, false])

        probe.finishDisable()
        try await disableTask.value
        try await enableTask.value
        XCTAssertEqual(probe.calls, [true, false, true])
        XCTAssertTrue(probe.indexed)
    }
}
