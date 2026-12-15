import Foundation
import SwiftData
import MadarCore
import MadarData

struct DiaryYearbookYearIndex: Sendable {
    fileprivate struct Source: Equatable, Sendable {
        let store: ObjectIdentifier
        let generation: Int
        let today: GregorianDay
        let timeZoneID: String
    }

    fileprivate let source: Source
    let years: [Int]
}

struct DiaryYearbookPreflight: Equatable, Sendable {
    let dayCount: Int
    let photoCount: Int
    let excludedPhotoCount: Int
    let referencedAttachmentCount: Int
    let missingMediaCount: Int
}

extension AppDiaryService {
    func yearbookPreview(
        _ options: DiaryExportOptions, cachedYearIndex: DiaryYearbookYearIndex? = nil
    ) async throws -> (yearIndex: DiaryYearbookYearIndex, pages: [DiaryExportPage], preflight: DiaryYearbookPreflight) {
        try authorizeRead()
        let container = app.container, generation = app.storeGeneration
        let configuration = dayReadConfiguration, zone = app.activePlace.timeZone
        let today = try await currentDayOffMain()
        let source = DiaryYearbookYearIndex.Source(
            store: ObjectIdentifier(container), generation: generation, today: today, timeZoneID: zone.identifier
        )
        let knownYears = cachedYearIndex.flatMap { $0.source == source ? $0.years : nil }
        let preview = try await Self.readYearbookPreview(options, knownYears: knownYears, container: container, today: today, configuration: configuration, zone: zone)
        try Task.checkCancellation()
        try authorizeRead()
        guard app.storeGeneration == generation, app.container === container else { throw CancellationError() }
        let index = DiaryYearbookYearIndex(source: source, years: preview.years)
        let pages = try Self.finishExportPages(preview.batch, context: ModelContext(container))
        let contents = DiaryExportContents(pages: pages, format: "pdf")
        let missingIDs = preview.batch.missingMediaIDs.union(Set(pages.flatMap(\.media).filter { $0.kind == "missing" }.map(\.id)))
        let preflight = DiaryYearbookPreflight(
            dayCount: pages.count,
            photoCount: contents.photoCount,
            excludedPhotoCount: preview.batch.excludedPhotoIDs.count,
            referencedAttachmentCount: contents.pdfReferencedAttachmentCount,
            missingMediaCount: missingIDs.count
        )
        return (index, pages, preflight)
    }

    @concurrent private static func readYearbookPreview(
        _ options: DiaryExportOptions, knownYears: [Int]?, container: ModelContainer, today: GregorianDay, configuration: DiaryDayReadConfiguration, zone: TimeZone
    ) async throws -> (years: [Int], batch: DiaryExportPageBatch) {
        let context = ModelContext(container)
        let years = try knownYears ?? readExportYears(context: context, today: today, zone: zone)
        var selected = options
        selected.year = options.year ?? years.first ?? today.year
        let batch = try readExportPageBatch(selected, context: context, today: today, configuration: configuration)
        return (years, batch)
    }

    func exportYearbook(pages: [DiaryExportPage], year: Int, index: Bool) async throws -> DiaryExportArtifact {
        try authorizeRead()
        try Task.checkCancellation()
        guard !pages.isEmpty, pages.allSatisfy({ $0.day.year == year }) else {
            throw DataError.invalidValue("لا توجد صفحات لهذه السنة")
        }
        let generation = app.storeGeneration
        let dates = app.yearLabels(year, first: app.diaryFirstCalendar)
        let root = FileManager.default.temporaryDirectory
            .appending(path: "DiaryExport/" + UUID().uuidString, directoryHint: .isDirectory)
        do {
            let url = try await Self.renderYearbook(pages: pages, year: year, index: index, dates: dates, digits: digits, root: root)
            try Task.checkCancellation()
            try authorizeRead()
            guard generation == app.storeGeneration else { throw CancellationError() }
            return .init(url: url, dayCount: pages.count, format: "pdf", contents: DiaryExportContents(pages: pages, format: "pdf"))
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    @concurrent private static func renderYearbook(
        pages: [DiaryExportPage], year: Int, index: Bool, dates: MadarDateLabels, digits: MadarNumberFormatter, root: URL
    ) async throws -> URL {
        try Task.checkCancellation()
        exportBuildProbe?()
        let bytes = DiaryPDF.render(pages, digits: digits, coverYear: year, index: index, coverDates: dates)
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        let url = root.appending(path: "كتاب-" + String(year) + ".pdf")
        try bytes.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
}
