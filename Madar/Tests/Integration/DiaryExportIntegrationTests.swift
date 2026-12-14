import XCTest
import SwiftData
import UIKit
import PDFKit
import MadarCore
import MadarData
import MadarCommands
@testable import Madar
final class LockedFlags: @unchecked Sendable {
    private let lock = NSLock(); private var items: [Bool] = []
    func record(_ value: Bool) { lock.lock(); items.append(value); lock.unlock() }
    var values: [Bool] { lock.lock(); defer { lock.unlock() }; return items }
}
@MainActor final class DiaryExportIntegrationTests:XCTestCase {
    func testPreShareSummaryNamesIncludedContentWithoutCopyingDiaryAmounts() throws {
        let day = try GregorianDay("2024-03-11")
        let pages = [DiaryExportPage(day: day, title: "التاريخان", lines: [
            .init(id: "written", at: .now, text: "هامش خاص", kind: "normal"),
            .init(id: "money", at: .now, text: "صرفت ٩٩٩ ر.س", kind: "mal"),
            .init(id: "margin", at: .now, text: "ملاحظة جانبية", kind: "margin"),
            .init(id: "opened-letter", at: .now, text: "رسالة مفتوحة", kind: "letter")
        ], media: [
            .init(id: UUID(), entryID: "written", kind: "photo", contentType: "image/jpeg", data: Data([1]), duration: nil),
            .init(id: UUID(), entryID: "written", kind: "audio", contentType: "audio/mp4", data: Data([2]), duration: nil),
            .init(id: UUID(), entryID: "written", kind: "missing", contentType: "video/mp4", data: Data(), duration: nil),
            .init(id: UUID(), entryID: "written", kind: "doc", contentType: "application/pdf", data: Data([3]), duration: nil),
            .init(id: UUID(), entryID: "written", kind: "attachment", contentType: "application/octet-stream", data: Data([4]), duration: nil)
        ])]

        let summary = DiaryExportContents(pages: pages, format: "markdown")

        XCTAssertTrue(summary.hasWriting)
        XCTAssertTrue(summary.hasMargins)
        XCTAssertTrue(summary.hasOpenedLetters)
        XCTAssertTrue(summary.hasSectionLines)
        XCTAssertEqual(summary.photoCount, 1)
        XCTAssertEqual(summary.audioCount, 1)
        XCTAssertEqual(summary.documentCount, 1)
        XCTAssertEqual(summary.otherMediaCount, 1)
        XCTAssertEqual(summary.missingMediaCount, 1)
        // The summary retains only content types/counts; it cannot disclose the amount or private line text.
        let encoded = try String(decoding: JSONEncoder().encode(summary), as: UTF8.self)
        XCTAssertFalse(encoded.contains("٩٩٩"))
        XCTAssertFalse(encoded.contains("هامش خاص"))

        let pdfSummary = DiaryExportContents(pages: pages, format: "pdf")
        XCTAssertEqual(pdfSummary.photoCount, 1)
        XCTAssertEqual(pdfSummary.pdfReferencedAttachmentCount, 3)
        XCTAssertEqual(pdfSummary.audioCount, 0, "A PDF refers to the recording but does not embed its bytes")
    }

    func testDayOnePickerCancellationIsDistinctFromFileReadFailure() {
        XCTAssertTrue(DiaryDayOnePickerFailure.isCancellation(CocoaError(.userCancelled)))
        XCTAssertTrue(DiaryDayOnePickerFailure.isCancellation(URLError(.cancelled)))
        XCTAssertFalse(DiaryDayOnePickerFailure.isCancellation(CocoaError(.fileReadUnknown)))
    }

    func testBatchKeepsRevisionsMarginsOpenedLettersAndEmptyFrozenDays() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryExportBatch-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let service = AppDiaryService(app: app), context = ModelContext(container)
        let first = try GregorianDay("2024-03-11"), second = first.adding(days: 1)
        let original = Entry(); original.dayKey = first.description; original.text = "ORIGINAL-REPLACED"; context.insert(original)
        let revision = Entry(); revision.dayKey = first.description; revision.text = "**النص المصحح**"; revision.textFormat = "markdown"
        revision.source = "revision"; revision.sourceID = original.id.uuidString; context.insert(revision)
        let deleted = Entry(); deleted.dayKey = first.description; deleted.text = "DO-NOT-EXPORT-DELETED"; deleted.deletedAt = .now; context.insert(deleted)
        let merged = Entry(); merged.dayKey = first.description; merged.text = "DO-NOT-EXPORT-MERGED"; merged.mergedInto = revision.id; context.insert(merged)
        let margin = MarginNote(); margin.targetDayKey = first.description; margin.writtenDayKey = second.description; margin.text = "هامش من الغد"; context.insert(margin)
        let page = DayPage(); page.dayKey = second.description; page.questionAnswer = "جواب محفوظ"; context.insert(page)
        let opened = Letter(); opened.state = "opened"; opened.openedAt = first.date(in: app.activePlace.timeZone); opened.text = "رسالة مفتوحة"; context.insert(opened)
        for state in ["sealed", "eligible"] {
            let letter = Letter(); letter.state = state; letter.text = "DO-NOT-EXPORT-" + state; context.insert(letter)
        }
        let frozen = DeviceSetting(); frozen.key = "sys.diaryAutoLines." + first.description; frozen.valueJSON = Data("[]".utf8); context.insert(frozen)
        for day in [first, second] {
            let prayer = PrayerLog(); prayer.dayKey = day.description; prayer.prayer = "fajr"; prayer.status = "alone"; context.insert(prayer)
        }
        let future = Entry(); future.dayKey = "2200-01-01"; future.text = "DO-NOT-EXPORT-FUTURE"; context.insert(future)
        try context.save()
        var options = DiaryExportOptions(); options.year = 2024; options.month = 3
        let pages = try service.exportPages(options)
        XCTAssertEqual(pages.map(\.day), [first, second])
        XCTAssertEqual(pages[0].lines.filter { $0.kind == "normal" }.map(\.text), [DayOneMarkdown.readable("**النص المصحح**")])
        XCTAssertEqual(pages[0].lines.filter { $0.kind == "margin" }.map(\.text), ["هامش من الغد"])
        XCTAssertEqual(pages[0].lines.filter { $0.kind == "letter" }.map(\.text), ["رسالة مفتوحة"])
        XCTAssertFalse(pages[0].lines.contains { $0.kind == "salah" }, "An empty frozen snapshot replaces the live source")
        XCTAssertTrue(pages[1].lines.contains { $0.kind == "salah" && $0.text == "صلّيت الفجر وحدي" })
        XCTAssertEqual(pages[1].lines.filter { $0.id.hasSuffix("answer") }.map(\.text), ["جواب محفوظ"])
        XCTAssertTrue(pages[1].lines.contains { $0.kind == "margin" && $0.text.hasPrefix("كتبت في هامش ") && $0.text.hasSuffix("هامش من الغد") })
        XCTAssertFalse(pages.flatMap(\.lines).contains { $0.text.contains("DO-NOT") || $0.text.contains("ORIGINAL") })
        options.sources = false; options.margins = false
        XCTAssertFalse(try service.exportPages(options).flatMap(\.lines).contains { ["salah", "margin"].contains($0.kind) })
    }

    /// Review plan 02 §٥: a margin written in January on an empty 31 December offers that year and appears once on each
    /// day it concerns while margins are on; with margins off neither day is exported for the margin alone.
    func testMarginOnAnEmptyDayOfAnotherYearIsExportedOnBothDaysOnlyWhenMarginsAreOn() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryExportMargin-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let service = AppDiaryService(app: app), context = ModelContext(container)
        let target = try GregorianDay("2025-12-31"), written = try GregorianDay("2026-01-05")
        let margin = MarginNote(); margin.targetDayKey = target.description; margin.writtenDayKey = written.description; margin.text = "هامش على آخر يوم"; context.insert(margin)
        try context.save()
        XCTAssertTrue(try service.exportYears().contains(2025))
        var options = DiaryExportOptions(); options.sources = false; options.year = 2025
        let last = try service.exportPages(options)
        XCTAssertEqual(last.map(\.day), [target])
        XCTAssertEqual(last.flatMap(\.lines).filter { $0.kind == "margin" }.map(\.text), ["هامش على آخر يوم"])
        options.year = 2026
        let next = try service.exportPages(options)
        XCTAssertEqual(next.map(\.day), [written])
        XCTAssertEqual(next.flatMap(\.lines).filter { $0.kind == "margin" }.count, 1)
        options.margins = false
        XCTAssertTrue(try service.exportPages(options).isEmpty)
        options.year = 2025
        XCTAssertTrue(try service.exportPages(options).isEmpty)
    }

    func testBatchExportsThousandsOfStoredDaysWithoutChangingTheirKeys() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryExportVolume-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let context = ModelContext(container), first = try GregorianDay("2010-01-01")
        for offset in 0..<2263 {
            let entry = Entry(); entry.dayKey = first.adding(days: offset).description
            entry.text = "صفحة محفوظة \(offset)"; entry.dayPolicy = "legacy@0"; context.insert(entry)
        }
        try context.save()
        let start = Date(), pages = try AppDiaryService(app: app).exportPages(.init())
        XCTAssertEqual(pages.count, 2263)
        XCTAssertEqual(pages.first?.day.description, "2010-01-01")
        XCTAssertEqual(pages.last?.day.description, "2016-03-12")
        XCTAssertEqual(pages.first?.lines.map(\.text), ["صفحة محفوظة 0"])
        XCTAssertEqual(pages.last?.lines.map(\.text), ["صفحة محفوظة 2262"])
        add(XCTAttachment(string: "2263 synthetic stored days: exportPages \(Date().timeIntervalSince(start)) seconds"))
    }

    /// B2-3: building the PDF / zip (photo re-encoding, hashing, archive) must not run on the main thread.
    func testExportFileIsBuiltOffTheMainThread() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryExportThread-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let service = AppDiaryService(app: app), context = ModelContext(container)
        let entry = Entry(); entry.dayKey = "2024-03-11"; entry.text = "سطر للتصدير"; context.insert(entry); try context.save()
        let seen = LockedFlags()
        AppDiaryService.exportBuildProbe = { seen.record(Thread.isMainThread) }
        defer { AppDiaryService.exportBuildProbe = nil }
        for format in ["pdf", "markdown", "json"] {
            var options = DiaryExportOptions(); options.format = format; options.year = 2024
            let artifact = try await service.exportDiary(options)
            try? FileManager.default.removeItem(at: artifact.url.deletingLastPathComponent())
        }
        XCTAssertEqual(seen.values, [false, false, false])
    }

    func testExportDiscardsTheFileWhenTheActiveStoreChangesDuringRendering() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryExportRebind-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try MadarContainerFactory.makeLocal(at: root.appending(path: "Original"))
        let replacement = try MadarContainerFactory.makeLocal(at: root.appending(path: "Replacement"))
        let app = try AppSession(container: original, groupDirectory: root)
        app.authorizeProtectedData()
        let context = ModelContext(original)
        let entry = Entry()
        entry.dayKey = "2024-03-11"
        entry.text = "صفحة من السجل السابق"
        context.insert(entry)
        try context.save()

        let service = AppDiaryService(app: app)
        let exportDirectory = FileManager.default.temporaryDirectory.appending(path: "DiaryExport")
        let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: exportDirectory.path)) ?? [])
        let rendering = expectation(description: "Export is rendering the original store")
        let gate = DispatchSemaphore(value: 0)
        AppDiaryService.exportBuildProbe = {
            rendering.fulfill()
            _ = gate.wait(timeout: .now() + 10)
        }
        defer { AppDiaryService.exportBuildProbe = nil }

        let task = Task { try await service.exportDiary(.init(format: "markdown", year: 2024)) }
        await fulfillment(of: [rendering], timeout: 10)
        app.bindContainer(replacement)
        gate.signal()
        do {
            let file = try await task.value
            try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent())
            XCTFail("An old store’s export must not be presented after the store changes")
        } catch is CancellationError {
            let remaining = Set(try FileManager.default.contentsOfDirectory(atPath: exportDirectory.path))
            XCTAssertTrue(remaining.subtracting(existing).isEmpty, "The cancelled export must remove its temporary file")
        }
    }

    func testFrozenSourcesMediaSealedExclusionAndOutputFormats() async throws {
        let root=FileManager.default.temporaryDirectory.appending(path:"DiaryExportTest-\(UUID())");defer{try? FileManager.default.removeItem(at:root)}
        let container=try MadarContainerFactory.makeLocal(at:root.appending(path:"Data")),app=try AppSession(container:container,groupDirectory:root),service=AppDiaryService(app:app)
        XCTAssertThrowsError(try service.exportPages(.init()));app.authorizeProtectedData()
        let context=ModelContext(container),entry=Entry(),photo=Media(),audio=Media(),sealed=Letter(),note=MarginNote(),frozen=DeviceSetting(),prayer=PrayerLog()
        entry.dayKey="2024-03-11";entry.text=String(repeating:"سطر محفوظ بالنص العربي. ",count:800)+" LAST-PARAGRAPH";context.insert(entry)
        photo.kind="photo";photo.contentType="image/jpeg";photo.data=UIGraphicsImageRenderer(size:CGSize(width:80,height:80)).jpegData(withCompressionQuality:1){renderer in UIColor.orange.setFill();renderer.fill(CGRect(x:0,y:0,width:80,height:80))};context.insert(photo)
        audio.kind="audio";audio.contentType="audio/mp4";audio.data=Data([7,8,9,10]);context.insert(audio);entry.attachmentMediaIDs=[photo.id];entry.mediaID=audio.id
        sealed.text="DO-NOT-EXPORT-SEALED";context.insert(sealed)
        note.targetDayKey=entry.dayKey;note.writtenDayKey="2024-03-12";note.text="هامش تاريخي";context.insert(note)
        prayer.dayKey=entry.dayKey;prayer.prayer="fajr";prayer.status="alone";context.insert(prayer)
        frozen.key="sys.diaryAutoLines."+entry.dayKey;frozen.valueJSON=try JSONEncoder().encode([DiaryAutoLine(id:"frozen",at:entry.eventAt,text:"صلّيت الفجر جماعة",kind:"salah"),DiaryAutoLine(id:"frozen-quran",at:entry.eventAt,text:"قرأت صفحة من الورد",kind:"quran")]);context.insert(frozen);try context.save()
        var options=DiaryExportOptions();options.year=2024;options.month=3
        let standalone=DayPage();standalone.dayKey="2024-03-12";standalone.photoMediaID=photo.id;context.insert(standalone);try context.save()
        try await app.applySettingsAndWait(["notes.showPhoto":.bool(false)])
        let pages=try service.exportPages(options);XCTAssertEqual(pages.first{$0.day.description=="2024-03-12"}?.media.map(\.id),[photo.id]);XCTAssertTrue(pages.flatMap(\.lines).contains{$0.text=="قرأت صفحة من الورد"});XCTAssertFalse(pages.flatMap(\.lines).contains{$0.text=="صلّيت الفجر جماعة"},"Frozen prayer lines stay stored but are no longer exported");XCTAssertFalse(pages.flatMap(\.lines).contains{$0.text.contains("وحدي") || $0.text.contains("DO-NOT")})
        let pdf=try await service.exportDiary(options);defer{try? FileManager.default.removeItem(at:pdf.url.deletingLastPathComponent())}
        let document=try XCTUnwrap(PDFDocument(url:pdf.url));XCTAssertGreaterThan(document.pageCount,3);XCTAssertTrue(document.string?.contains("LAST-PARAGRAPH")==true)
        options.format="markdown";let md=try await service.exportDiary(options);defer{try? FileManager.default.removeItem(at:md.url.deletingLastPathComponent())}
        let files=try DiaryExportArchive.files(Data(contentsOf:md.url));XCTAssertEqual(files["media/"+audio.id.uuidString+".mp4"],audio.data);XCTAssertEqual(files["media/"+photo.id.uuidString+".jpeg"],photo.data)
        let text=String(data:try XCTUnwrap(files["days/2024-03-11.md"]),encoding:.utf8)!;XCTAssertTrue(text.contains("هامش تاريخي"));XCTAssertTrue(text.contains("قرأت صفحة من الورد"));XCTAssertFalse(text.contains("صلّيت الفجر جماعة"));XCTAssertFalse(text.contains("DO-NOT"))
        options.format="json";let json=try await service.exportDiary(options);defer{try? FileManager.default.removeItem(at:json.url.deletingLastPathComponent())}
        let jsonFiles=try DiaryExportArchive.files(Data(contentsOf:json.url)),object=try XCTUnwrap(JSONSerialization.jsonObject(with:try XCTUnwrap(jsonFiles["Journal.json"])) as? [String:Any]),rows=try XCTUnwrap(object["entries"] as? [[String:Any]])
        XCTAssertEqual((object["metadata"] as? [String:String])?["version"],"1.0");let row=try XCTUnwrap(rows.first);XCTAssertEqual((row["uuid"] as? String)?.count,32);XCTAssertTrue((row["text"] as? String)?.contains("dayone-moment://")==true);XCTAssertEqual((row["photos"] as? [[String:Any]])?.count,1)
        XCTAssertFalse(String(data:try XCTUnwrap(jsonFiles["Journal.json"]),encoding:.utf8)!.contains("DO-NOT"))
        // B2-3: every line keeps its own time and zone, and the one sealed letter is named as left out.
        let lineFile=try XCTUnwrap(JSONSerialization.jsonObject(with:try XCTUnwrap(jsonFiles["Madar-lines.json"])) as? [String:Any]),lineRows=try XCTUnwrap(lineFile["lines"] as? [[String:Any]])
        XCTAssertTrue(lineRows.contains{($0["text"] as? String)=="قرأت صفحة من الورد" && ($0["at"] as? String)?.isEmpty==false && ($0["timeZone"] as? String)?.isEmpty==false})
        XCTAssertFalse(String(data:try XCTUnwrap(jsonFiles["Madar-lines.json"]),encoding:.utf8)!.contains("DO-NOT"))
        XCTAssertEqual(json.omittedNote,"لا يشمل رسالة مختومة واحدة لم تُفتح بعد.")
        options.sources=false;options.margins=false
        let withoutSections = try service.exportPages(options).flatMap(\.lines)
        XCTAssertFalse(withoutSections.contains { ["margin", "salah", "quran", "mihbara", "habits", "mal"].contains($0.kind) })
        for format in ["pdf", "markdown", "json"] {
            options.format = format
            let filtered = try await service.exportDiary(options)
            XCTAssertFalse(filtered.contents.hasSectionLines, "The sections switch must apply to \(format)")
            if format == "pdf" {
                XCTAssertFalse(try XCTUnwrap(PDFDocument(url: filtered.url)?.string).contains("قرأت صفحة من الورد"))
            } else {
                let archive = try DiaryExportArchive.files(Data(contentsOf: filtered.url))
                let filename = format == "json" ? "Madar-lines.json" : "days/2024-03-11.md"
                XCTAssertFalse(String(data: try XCTUnwrap(archive[filename]), encoding: .utf8)!.contains("قرأت صفحة من الورد"))
            }
            try? FileManager.default.removeItem(at: filtered.url.deletingLastPathComponent())
        }
        options.year=2020;do { _ = try await service.exportDiary(options); XCTFail("expected an empty-period error") } catch {}
    }
}
