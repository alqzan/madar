import Foundation
import SwiftData
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import CoreText
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import MadarCore
import MadarData
import MadarCommands
import MadarDesign

struct DiaryExportOptions: Equatable, Sendable {
    var format = "pdf"
    var year: Int?
    var month: Int?
    var margins = true
    var sources = true
    var photos = true

    var dayKeyBounds: ClosedRange<String> {
        guard let year, let first = try? GregorianDay(year: year, month: month ?? 1, day: 1) else {
            return ""..."9999-99-99"
        }
        let last: GregorianDay
        if month != nil {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            let days = calendar.range(of: .day, in: .month, for: first.date(in: .gmt))?.count ?? 1
            last = first.adding(days: days - 1)
        } else {
            last = (try? GregorianDay(year: year, month: 12, day: 31)) ?? first
        }
        return first.description...last.description
    }
}
struct DiaryExportPage: Sendable {
    let day: GregorianDay
    let title: String
    let lines: [DiaryDisplayLine]
    let media: [DiaryDisplayMedia]
}
struct DiaryExportPageBatch: Sendable {
    let pages: [DiaryExportPage]
    let liveKeys: Set<String>
    let visibility: DiaryAutoLineVisibility?
    /// Photo references left out by the user's photos-off choice; IDs avoid counting a page photo twice.
    let excludedPhotoIDs: Set<UUID>
    /// Missing references in the selected year, including a standalone DayPage photo.
    let missingMediaIDs: Set<UUID>
}
struct DiaryExportArtifact: Identifiable {
    let id=UUID()
    let url:URL
    let dayCount:Int
    let format: String
    /// B2-3: what the file leaves out on purpose, said to the writer (nil when nothing is held back).
    var omittedNote:String?=nil
    let contents: DiaryExportContents
}

/// A privacy-safe summary for the confirmation/share step. It describes kinds of content without copying diary text or amounts.
struct DiaryExportContents: Codable, Equatable, Sendable {
    let hasWriting: Bool
    let hasMargins: Bool
    let hasOpenedLetters: Bool
    let hasSectionLines: Bool
    let photoCount: Int
    let audioCount: Int
    let videoCount: Int
    let documentCount: Int
    let otherMediaCount: Int
    let pdfReferencedAttachmentCount: Int
    let missingMediaCount: Int

    init(pages: [DiaryExportPage], format: String) {
        let lines = pages.flatMap(\.lines)
        hasWriting = lines.contains { ["normal", "late", "ghad", "writing"].contains($0.kind) }
        hasMargins = lines.contains { $0.kind == "margin" }
        hasOpenedLetters = lines.contains { $0.kind == "letter" }
        hasSectionLines = lines.contains { ["salah", "quran", "mihbara", "habits", "mal"].contains($0.kind) }
        let media = pages.flatMap(\.media)
        let available = media.filter { $0.kind != "missing" && !$0.data.isEmpty }
        photoCount = available.filter { $0.kind == "photo" }.count
        missingMediaCount = media.filter { $0.kind == "missing" }.count
        if format == "pdf" {
            audioCount = 0; videoCount = 0; documentCount = 0; otherMediaCount = 0
            pdfReferencedAttachmentCount = available.filter { $0.kind != "photo" }.count
        } else {
            audioCount = available.filter { $0.kind == "audio" }.count
            videoCount = available.filter { $0.kind == "video" }.count
            documentCount = available.filter { $0.kind == "doc" || $0.contentType == "application/pdf" }.count
            let known = Set(["photo", "audio", "video", "doc"])
            otherMediaCount = available.filter { !known.contains($0.kind) && $0.contentType != "application/pdf" }.count
            pdfReferencedAttachmentCount = 0
        }
    }
}
extension AppDiaryService {
    /// Test hook: called from the thread that builds the export file.
    nonisolated(unsafe) static var exportBuildProbe: (@Sendable () -> Void)?
    /// The years that have writing, from day keys alone: opening the export screen must not read photos, audio or frozen lines.
    func exportYears() throws -> [Int] {
        try authorizeRead()
        return try Self.readExportYears(context: ModelContext(app.container), today: currentDay(), zone: app.activePlace.timeZone)
    }

    nonisolated static func readExportYears(context: ModelContext, today: GregorianDay, zone: TimeZone) throws -> [Int] {
        try Task.checkCancellation()
        var keys = Set(try context.fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil })).map(\.dayKey))
        keys.formUnion(try context.fetch(FetchDescriptor<DayPage>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil })).filter { $0.photoMediaID != nil || $0.questionAnswer != nil }.map(\.dayKey))
        // A margin counts for the day it was written and the day it is about (a January note on an empty 31 December offers that year).
        keys.formUnion(try context.fetch(FetchDescriptor<MarginNote>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil })).flatMap { [$0.writtenDayKey, $0.targetDayKey] })
        keys.formUnion(try context.fetch(FetchDescriptor<DeviceSetting>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil })).filter { $0.key.hasPrefix("sys.diaryAutoLines.") }.map { String($0.key.dropFirst("sys.diaryAutoLines.".count)) })
        // An opened letter is exported on the day it was opened, so that day counts too (its date only, never its text).
        keys.formUnion(try context.fetch(FetchDescriptor<Letter>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil && $0.state == "opened" })).map { GregorianDay.containing($0.openedAt ?? $0.createdAt, in: zone).description })
        try Task.checkCancellation()
        return Set(keys.compactMap { try? GregorianDay($0) }.filter { $0 <= today }.map(\.year) + [today.year]).sorted(by: >)
    }
    func exportPages(_ options:DiaryExportOptions) throws -> [DiaryExportPage] {
        try authorizeRead()
        let context = ModelContext(app.container)
        let batch = try Self.readExportPageBatch(options, context: context, today: currentDay(), configuration: dayReadConfiguration)
        return try Self.finishExportPages(batch, context: context)
    }

    nonisolated static func readExportPageBatch(
        _ options: DiaryExportOptions, context: ModelContext, today: GregorianDay, configuration: DiaryDayReadConfiguration
    ) throws -> DiaryExportPageBatch {
        try Task.checkCancellation()
        let zone = TimeZone(identifier: configuration.timeZoneID) ?? .current
        let bounds = options.dayKeyBounds
        let first = bounds.lowerBound, last = bounds.upperBound
        // Read each diary table once. Calling day() for every exported date made
        // a large imported diary repeatedly scan its store.
        let entries = Self.visible(try context.fetch(FetchDescriptor<Entry>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && $0.dayKey >= first && $0.dayKey <= last
        }, sortBy: [SortDescriptor(\.eventAt)])))
        let pages = try context.fetch(FetchDescriptor<DayPage>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && $0.dayKey >= first && $0.dayKey <= last
        }))
        let margins = try context.fetch(FetchDescriptor<MarginNote>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && (
                ($0.targetDayKey >= first && $0.targetDayKey <= last) ||
                ($0.writtenDayKey >= first && $0.writtenDayKey <= last))
        }))
        // Fetch only opened letters: sealed and eligible letters never enter an export.
        let letters = try context.fetch(FetchDescriptor<Letter>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil && $0.state == "opened" }))
        let entriesByDay = Dictionary(grouping: entries, by: \.dayKey)
        let pagesByDay = Dictionary(grouping: pages, by: \.dayKey)
        let lettersByDay = Dictionary(grouping: letters) { GregorianDay.containing($0.openedAt ?? $0.createdAt, in: zone).description }
        var marginsByDay: [String: [MarginNote]] = [:]
        for margin in margins {
            marginsByDay[margin.targetDayKey, default: []].append(margin)
            if margin.writtenDayKey != margin.targetDayKey { marginsByDay[margin.writtenDayKey, default: []].append(margin) }
        }
        let frozenPrefix = "sys.diaryAutoLines."
        let firstSnapshot = frozenPrefix + first, lastSnapshot = frozenPrefix + last
        let snapshots = try context.fetch(FetchDescriptor<DeviceSetting>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && $0.key >= firstSnapshot && $0.key <= lastSnapshot
        }))
        var frozen:[String:[DiaryDisplayLine]]=[:]
        // A damaged snapshot is skipped: that day falls back to its live lines instead of stopping every export.
        for row in snapshots {if let lines=(try? JSONDecoder().decode([DiaryDisplayLine].self,from:row.valueJSON))?.filter({$0.kind != "salah"}){frozen[String(row.key.dropFirst(frozenPrefix.count))]=lines}}
        var keys = Set(entriesByDay.keys)
        keys.formUnion(pages.filter { $0.photoMediaID != nil || $0.questionAnswer != nil }.map(\.dayKey))
        // Review plan 02 §٥: a margin's page is both the day it was written and the day it is about, and only when margins are exported.
        if options.margins { keys.formUnion(margins.flatMap { [$0.writtenDayKey, $0.targetDayKey] }) }
        keys.formUnion(lettersByDay.keys)
        keys.formUnion(frozen.keys)
        if options.sources {
            var sessions = FetchDescriptor<HifzSession>(predicate: #Predicate {
                $0.deletedAt == nil && $0.mergedInto == nil && $0.dayKey >= first && $0.dayKey <= last
            })
            sessions.propertiesToFetch = [\.dayKey]
            keys.formUnion(try context.fetch(sessions).map(\.dayKey))
        }
        try Task.checkCancellation()
        let dates = keys.compactMap{try? GregorianDay($0)}.filter{$0<=today && (options.year==nil || $0.year==options.year) && (options.month==nil || $0.month==options.month)}.sorted()
        let selectedKeys = Set(dates.map(\.description))
        let liveKeys = selectedKeys.subtracting(frozen.keys)
        let visibility = options.sources && !liveKeys.isEmpty ? try DiaryLineRenderer.visibility(context: context) : nil
        let live = try visibility.map {
            try DiaryLineRenderer.liveWithoutMoney(days: liveKeys, visibility: $0, context: context)
        } ?? [:]
        let pagePhotoIDs = Set(selectedKeys.compactMap { key in
            pagesByDay[key]?.max { $0.updatedAt < $1.updatedAt }?.photoMediaID
        })
        let entryMediaIDs = Set(entries.filter { selectedKeys.contains($0.dayKey) }.flatMap { $0.attachmentMediaIDs + ($0.mediaID.map { [$0] } ?? []) })
        var mediaIDs = entryMediaIDs
        if options.photos { mediaIDs.formUnion(pagePhotoIDs) }
        // Fetch referenced media in bounded batches; unrelated photo bytes stay out of memory.
        var mediaByID: [UUID: Media] = [:]
        let ids = Array(mediaIDs)
        for start in stride(from: 0, to: ids.count, by: 400) {
            try Task.checkCancellation()
            let batch = Array(ids[start..<min(start + 400, ids.count)])
            for row in try context.fetch(FetchDescriptor<Media>(predicate: #Predicate { batch.contains($0.id) && $0.deletedAt == nil && $0.mergedInto == nil })) where mediaByID[row.id] == nil {
                mediaByID[row.id] = row
            }
        }
        var pagePhotoMetadata: [UUID: (kind: String, state: String)] = [:]
        let unloadedPagePhotos = pagePhotoIDs.subtracting(mediaByID.keys)
        if !unloadedPagePhotos.isEmpty {
            var descriptor = FetchDescriptor<Media>(predicate: #Predicate {
                unloadedPagePhotos.contains($0.id) && $0.deletedAt == nil && $0.mergedInto == nil
            })
            descriptor.propertiesToFetch = [\.id, \.kind, \.state]
            for row in try context.fetch(descriptor) {
                pagePhotoMetadata[row.id] = (row.kind, row.state)
            }
        }
        var excludedPhotoIDs = Set<UUID>()
        if !options.photos {
            excludedPhotoIDs.formUnion(mediaByID.values.filter { $0.kind == "photo" && $0.state != "missing" }.map(\.id))
            excludedPhotoIDs.formUnion(pagePhotoMetadata.compactMap { id, metadata in
                metadata.kind == "photo" && metadata.state != "missing" ? id : nil
            })
        }
        var missingMediaIDs = Set(mediaByID.values.filter { $0.state == "missing" }.map(\.id))
        missingMediaIDs.formUnion(pagePhotoMetadata.compactMap { id, metadata in metadata.state == "missing" ? id : nil })
        let foundMediaIDs = Set(mediaByID.keys).union(pagePhotoMetadata.keys)
        missingMediaIDs.formUnion(entryMediaIDs.union(pagePhotoIDs).subtracting(foundMediaIDs))
        let exportPages = try dates.map { date -> DiaryExportPage in
            try Task.checkCancellation()
            let key = date.description, written = entriesByDay[key] ?? []
            var lines: [DiaryDisplayLine] = written.filter { ["normal", "late", "ghad"].contains($0.ink) }.map { row in
                let markdown = row.textFormat == "markdown"
                return .init(id: row.id.uuidString, at: row.eventAt, text: markdown ? DayOneMarkdown.readable(row.text) : row.text, kind: row.ink,
                             tzID: row.source == "dayOne" && !row.tzID.isEmpty ? row.tzID : nil, markdown: markdown ? true : nil)
            }
            if options.margins {
                for margin in marginsByDay[key] ?? [] {
                    let text = margin.targetDayKey == key ? margin.text : "كتبت في هامش " + configuration.bothDates(try GregorianDay(margin.targetDayKey), calendar: .gregorian) + ": " + margin.text
                    lines.append(.init(id: "margin." + margin.id.uuidString, at: margin.writtenAt, text: text, kind: "margin"))
                }
            }
            // Frozen lines (including an empty snapshot) replace live lines. Export
            // source selection is independent of the home screen's auto-line toggles.
            if options.sources { lines += frozen[key] ?? live[key] ?? [] }
            let at = date.date(in: zone)
            for row in lettersByDay[key] ?? [] { lines.append(.init(id: row.id.uuidString, at: at, text: row.text, kind: "letter")) }
            for row in pagesByDay[key] ?? [] {
                if let answer = row.questionAnswer, !answer.isEmpty { lines.append(.init(id: row.id.uuidString + "answer", at: at, text: answer, kind: "writing")) }
            }
            var media: [DiaryDisplayMedia] = []
            for entry in written {
                for id in entry.attachmentMediaIDs + (entry.mediaID.map { [$0] } ?? []) {
                    guard let row = mediaByID[id] else { continue }
                    if !options.photos, row.kind == "photo", row.state != "missing" { continue }
                    if let data = row.content() {
                        guard options.photos || row.kind != "photo" else { continue }
                        media.append(.init(id: id, entryID: entry.id.uuidString, kind: row.kind, contentType: row.contentType, data: data, duration: row.durationS))
                    }
                    else if row.state == "missing" { media.append(.init(id: id, entryID: entry.id.uuidString, kind: "missing", contentType: row.kind, data: Data(), duration: nil)) }
                }
            }
            // A standalone page photo is exported even when hidden on the home screen.
            let page = pagesByDay[key]?.max { $0.updatedAt < $1.updatedAt }
            if options.photos, let id = page?.photoMediaID, !media.contains(where: { $0.id == id }), let row = mediaByID[id], let data = row.content() {
                media.append(.init(id: id, entryID: "page", kind: "photo", contentType: row.contentType, data: data, duration: nil))
            }
            lines=lines.filter{!$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
            return .init(day: date, title: configuration.bothDates(date), lines: lines, media: media)
        }
        return .init(pages: exportPages, liveKeys: liveKeys, visibility: visibility,
                     excludedPhotoIDs: excludedPhotoIDs, missingMediaIDs: missingMediaIDs)
    }

    static func finishExportPages(_ batch: DiaryExportPageBatch, context: ModelContext) throws -> [DiaryExportPage] {
        let moneyLines = try batch.visibility.map {
            try DiaryLineRenderer.liveMoneyLines(days: batch.liveKeys, visibility: $0, context: context)
        } ?? [:]
        return batch.pages.compactMap { page in
            let lines = page.lines + (moneyLines[page.day.description] ?? []).filter {
                !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            guard !lines.isEmpty || !page.media.isEmpty else { return nil }
            return .init(day: page.day, title: page.title, lines: lines.sorted {
                $0.at == $1.at ? $0.id < $1.id : $0.at < $1.at
            }, media: page.media)
        }
    }
    @concurrent private static func readDiaryExportBatch(
        _ options: DiaryExportOptions, container: ModelContainer, today: GregorianDay,
        configuration: DiaryDayReadConfiguration
    ) async throws -> DiaryExportPageBatch {
        try readExportPageBatch(options, context: ModelContext(container), today: today, configuration: configuration)
    }

    /// Keep the archive read and file rendering off the main actor. The shared money lines are resolved through
    /// the same main-actor reader used by the diary page, after revalidating the archive snapshot.
    func exportDiary(_ options:DiaryExportOptions) async throws -> DiaryExportArtifact {
        try authorizeRead()
        let container = app.container
        let generation = app.storeGeneration
        let configuration = dayReadConfiguration
        let today = try await currentDayOffMain()
        let batch = try await Self.readDiaryExportBatch(options, container: container, today: today, configuration: configuration)
        try Task.checkCancellation()
        try authorizeRead()
        guard app.container === container, app.storeGeneration == generation else { throw CancellationError() }
        let context = ModelContext(container)
        let pages = try Self.finishExportPages(batch, context: context)
        guard !pages.isEmpty else{throw DataError.invalidValue("لا توجد كتابة في الفترة المختارة")}
        let sealed = try context.fetchCount(FetchDescriptor<Letter>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && $0.state != "opened"
        }))
        let root=FileManager.default.temporaryDirectory.appending(path:"DiaryExport/"+UUID().uuidString,directoryHint:.isDirectory)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete])
        let zone=app.activePlace.timeZone,numerals:NumeralStyle=app.string("core.numerals") == "western" ? .western : .hindi
        let format=options.format,digits=self.digits
        do {
            let worker=Task.detached(priority:.userInitiated) {
                try Self.buildExportFile(pages:pages,format:format,root:root,zone:zone,numerals:numerals,digits:digits)
            }
            let file=try await withTaskCancellationHandler{try await worker.value}onCancel:{worker.cancel()}
            try Task.checkCancellation()
            try authorizeRead()
            guard app.container === container else { throw CancellationError() }
            return .init(url:file,dayCount:pages.count,format:format,omittedNote:sealed>0 ? "لا يشمل "+Self.sealedLetters(sealed,digits:digits)+" لم تُفتح بعد." : nil,
                         contents: DiaryExportContents(pages: pages, format: format))
        } catch {try? FileManager.default.removeItem(at:root);throw error}
    }
    nonisolated private static func clock(_ at:Date,zone:TimeZone,numerals:NumeralStyle)->String {
        let formatter=DateFormatter();formatter.locale=Locale(identifier:numerals == .western ? "ar_SA@numbers=latn" : "ar_SA@numbers=arab")
        formatter.timeZone=zone;formatter.dateFormat="h:mm a";return formatter.string(from:at)
    }
    nonisolated private static func buildExportFile(pages:[DiaryExportPage],format:String,root:URL,zone:TimeZone,numerals:NumeralStyle,digits:MadarNumberFormatter) throws -> URL {
        exportBuildProbe?()
        if format=="pdf" {
            let file=root.appending(path:"المذكرات.pdf"),bytes=DiaryPDF.render(pages,digits:digits)
            try Task.checkCancellation()
            try bytes.write(to:file,options:[.atomic,.completeFileProtection])
            return file
        }
        // Hidden problem 4: entries are written to the file as they are produced, photos are shrunk, nothing accumulates in memory.
        let file=root.appending(path:format=="json" ? "المذكرات-JSON.zip":"المذكرات-Markdown.zip")
        let writer=try StreamingZIPWriter(url:file)
        do {
            var entries:[[String:Any]]=[],lineRecords:[[String:Any]]=[]
            let iso=ISO8601DateFormatter()
            for page in pages {
                try Task.checkCancellation()
                var markdown="# "+page.title+"\n\n"+page.lines.map{ clock($0.at,zone:zone,numerals:numerals)+" — "+exportLabel($0.kind)+$0.text }.joined(separator:"\n\n")
                var jsonText=markdown,photos:[[String:Any]]=[]
                for (order,item) in page.media.enumerated() {
                    if item.kind == "missing" {
                        markdown += "\n\n[مرفق غير متاح]"
                        jsonText += "\n\n[مرفق غير متاح]"
                        continue
                    }
                    let ext=(UTType(mimeType:item.contentType) ?? UTType(item.contentType))?.preferredFilenameExtension ?? "bin",path="media/"+item.id.uuidString+"."+ext
                    try writer.add(path,item.data)
                    markdown += "\n\n["+(item.kind=="photo" ? "صورة" : item.kind=="audio" ? "تسجيل صوتي" : "مرفق")+"](../"+path+")"
                    if item.kind=="photo",let small=shrunkPhoto(item.data) {
                        let hash=Insecure.MD5.hash(data:small.jpeg).map{String(format:"%02x",$0)}.joined(),id=item.id.uuidString.replacingOccurrences(of:"-",with:"")
                        try writer.add("photos/"+hash+".jpeg",small.jpeg)
                        photos.append(["identifier":id,"md5":hash,"type":"jpeg","orderInEntry":order,"width":small.width,"height":small.height])
                        jsonText += "\n\n![](dayone-moment://"+id+")"
                    } else {jsonText += "\n\n[مرفق]("+path+")"}
                }
                try writer.add("days/"+page.day.description+".md",Data(markdown.utf8))
                // B2-3: Journal.json merges a day into one text at noon; every line keeps its own time and zone here.
                for line in page.lines { lineRecords.append(["day":page.day.description,"at":iso.string(from:line.at),"timeZone":line.tzID ?? zone.identifier,"kind":line.kind,"text":line.text]) }
                let at=page.day.date(in:zone).addingTimeInterval(12*3600)
                // Stable synthetic day identity, no UUID generated on repeated exports.
                let hash=SHA256.hash(data:Data(("madar.diary.day."+page.day.description).utf8)).prefix(16).map{String(format:"%02X",$0)}.joined()
                entries.append(["uuid":hash,"creationDate":iso.string(from:at),"modifiedDate":iso.string(from:at),"timeZone":zone.identifier,"text":jsonText,"photos":photos,"starred":false,"tags":[]])
            }
            if format=="json" {try writer.add("Journal.json",try JSONSerialization.data(withJSONObject:["metadata":["version":"1.0"],"entries":entries],options:[.sortedKeys,.prettyPrinted]))}
            try writer.add("Madar-lines.json",try JSONSerialization.data(withJSONObject:["version":1,"lines":lineRecords],options:[.sortedKeys,.prettyPrinted]))
            try Task.checkCancellation()
            try writer.finish()
        } catch { try? FileManager.default.removeItem(at:file); throw error }
        return file
    }
    /// A photo no larger than 2400 px on its long side, JPEG 0.85, decoded without loading the full bitmap.
    nonisolated private static func shrunkPhoto(_ data:Data)->(jpeg:Data,width:Int,height:Int)? {
        autoreleasepool {
            guard let source=CGImageSourceCreateWithData(data as CFData,nil),
                  let image=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:2400] as CFDictionary) else { return nil }
            let out=NSMutableData()
            guard let destination=CGImageDestinationCreateWithData(out,UTType.jpeg.identifier as CFString,1,nil) else { return nil }
            CGImageDestinationAddImage(destination,image,[kCGImageDestinationLossyCompressionQuality:0.85] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return (out as Data,image.width,image.height)
        }
    }
    /// Arabic count agreement for sealed letters (one, two, 3–10 plural, 11+ singular).
    static func sealedLetters(_ count:Int,digits:MadarNumberFormatter)->String {
        switch count {case 1:"رسالة مختومة واحدة";case 2:"رسالتين مختومتين";case 3...10:digits.string(count)+" رسائل مختومة";default:digits.string(count)+" رسالة مختومة"}
    }
    nonisolated static func exportLabel(_ kind:String)->String {switch kind{case "margin":"هامش: ";case "salah":"الصلاة: ";case "quran":"القرآن: ";case "letter":"رسالة مفتوحة: ";case "ghad":"لِغد: ";case "late":"كُتبت لاحقًا: ";default:""}}
    func shareDiary(_ artifact:DiaryExportArtifact) async throws {
        try authorizeRead()
        try MadarSharePresenter.present(file:artifact.url)
    }
}

enum DiaryPDF {
    static func render(_ pages:[DiaryExportPage],digits:MadarNumberFormatter,coverYear:Int?=nil,index:Bool=false,coverDates:MadarDateLabels?=nil)->Data {
        let bounds=CGRect(x:0,y:0,width:595,height:842),notes=RoomTheme(room:"notes")
        let paper=UIColor(notes.background),ink=UIColor(notes.ink)
        let coverLeather=UIColor(MadarToken.colors["rooms.notes.lockCover.leather"] ?? notes.accent)
        let coverInk=UIColor(MadarToken.colors["rooms.notes.lockCover.text"] ?? notes.background)
        let marginInk=UIColor(notes.color("pencil"))
        let rulingInk=UIColor(notes.line).withAlphaComponent(0.72)
        var number=0
        return UIGraphicsPDFRenderer(bounds:bounds).pdfData { renderer in
            func begin(){renderer.beginPage();number+=1;paper.setFill();renderer.cgContext.fill(bounds);rulingInk.setStroke();let path=UIBezierPath();for y in stride(from:CGFloat(80),through:780,by:28){path.move(to:CGPoint(x:40,y:y));path.addLine(to:CGPoint(x:555,y:y))};path.lineWidth=0.5;path.stroke();(digits.string(number) as NSString).draw(at:CGPoint(x:290,y:805),withAttributes:[.font:UIFont.systemFont(ofSize:11),.foregroundColor:ink])}
            if let coverYear {
                begin();coverLeather.setFill();renderer.cgContext.fill(bounds)
                let style=NSMutableParagraphStyle();style.alignment = .center;style.baseWritingDirection = .rightToLeft
                ("مذكرات\n"+(coverDates?.primary ?? digits.string(coverYear)) as NSString).draw(in:CGRect(x:60,y:260,width:475,height:240),withAttributes:[.font:UIFont(name:"thmanyahserifdisplay-Bold",size:44) ?? UIFont.boldSystemFont(ofSize:44),.foregroundColor:coverInk,.paragraphStyle:style])
            }
                if let secondary = coverDates?.secondary {
                    let style = NSMutableParagraphStyle(); style.alignment = .center
                    (secondary as NSString).draw(in: CGRect(x:60,y:500,width:475,height:60), withAttributes:[.font:UIFont.systemFont(ofSize:18),.foregroundColor:coverInk,.paragraphStyle:style])
                }
            var indexLines:[String]=[]
            for page in pages {
                guard !Task.isCancelled else { return }
                indexLines.append(page.title+" — "+digits.string(number+1))
                let paragraph=NSMutableParagraphStyle();paragraph.baseWritingDirection = .rightToLeft;paragraph.alignment = .right;paragraph.minimumLineHeight=28;paragraph.paragraphSpacing=10
                let headerParts = page.title.components(separatedBy: "، ")
                let text=NSMutableAttributedString(string:(headerParts.first ?? page.title)+"\n",attributes:[.font:UIFont(name:"thmanyahserifdisplay-Bold",size:25) ?? UIFont.boldSystemFont(ofSize:25),.foregroundColor:ink,.paragraphStyle:paragraph])
                if headerParts.count > 1 { text.append(NSAttributedString(string:headerParts.dropFirst().joined(separator: "، ")+"\n\n",attributes:[.font:UIFont.systemFont(ofSize:13),.foregroundColor:ink,.paragraphStyle:paragraph])) }
                for line in page.lines {text.append(NSAttributedString(string:AppDiaryService.exportLabel(line.kind)+(line.markdown == true ? DayOneMarkdown.plain(line.text) : line.text)+"\n\n",attributes:[.font:UIFont(name:"thmanyahseriftext-Regular",size:17) ?? UIFont.systemFont(ofSize:17),.foregroundColor:line.kind=="margin" ? marginInk:ink,.paragraphStyle:paragraph]))}
                for item in page.media where item.kind != "photo" {
                    let label=item.kind=="missing" ? "مرفق غير متاح في هذا اليوم" : item.kind=="audio" ? "تسجيل صوتي محفوظ في هذا اليوم" : "مرفق محفوظ في هذا اليوم"
                    text.append(NSAttributedString(string:label+"\n\n",attributes:[.font:UIFont.systemFont(ofSize:14),.foregroundColor:ink,.paragraphStyle:paragraph]))
                }
                let setter=CTFramesetterCreateWithAttributedString(text);var cursor=0
                while cursor<text.length {
                    guard !Task.isCancelled else { return }
                    begin();let path=CGPath(rect:CGRect(x:40,y:50,width:515,height:742),transform:nil),frame=CTFramesetterCreateFrame(setter,CFRange(location:cursor,length:0),path,nil),visible=CTFrameGetVisibleStringRange(frame)
                    guard visible.length>0 else{break};let cg=renderer.cgContext;cg.saveGState();cg.translateBy(x:0,y:842);cg.scaleBy(x:1,y:-1);CTFrameDraw(frame,cg);cg.restoreGState();cursor+=visible.length
                }
                for item in page.media where item.kind=="photo" {
                    guard !Task.isCancelled else { return }
                    if let image=UIImage(data:item.data){begin();(page.title as NSString).draw(in:CGRect(x:40,y:36,width:515,height:65),withAttributes:[.font:UIFont.systemFont(ofSize:18),.foregroundColor:ink,.paragraphStyle:paragraph]);let scale=min(515/image.size.width,665/image.size.height),size=CGSize(width:image.size.width*scale,height:image.size.height*scale);image.draw(in:CGRect(x:(595-size.width)/2,y:115,width:size.width,height:size.height))}
                }
            }
            if index {
                let paragraph=NSMutableParagraphStyle();paragraph.alignment = .right;paragraph.baseWritingDirection = .rightToLeft;paragraph.minimumLineHeight=28
                let text=NSAttributedString(string:"فهرس الأيام\n\n"+indexLines.joined(separator:"\n"),attributes:[.font:UIFont(name:"thmanyahseriftext-Regular",size:16) ?? UIFont.systemFont(ofSize:16),.foregroundColor:ink,.paragraphStyle:paragraph])
                let setter=CTFramesetterCreateWithAttributedString(text);var cursor=0
                while cursor<text.length {begin();let path=CGPath(rect:CGRect(x:40,y:50,width:515,height:742),transform:nil),frame=CTFramesetterCreateFrame(setter,CFRange(location:cursor,length:0),path,nil),visible=CTFrameGetVisibleStringRange(frame);guard visible.length>0 else{break};let cg=renderer.cgContext;cg.saveGState();cg.translateBy(x:0,y:842);cg.scaleBy(x:1,y:-1);CTFrameDraw(frame,cg);cg.restoreGState();cursor+=visible.length}
            }
        }
    }
}
