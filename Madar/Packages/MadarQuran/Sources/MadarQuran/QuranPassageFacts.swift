import Foundation

/// «معي مصحفي» (owner, 4 Dec 2026): what a reader holding a paper mushaf needs to find a passage, read from the verified
/// page/line map only. No Quran text is carried here.
public struct QuranPassageFacts: Equatable, Sendable {
    public struct SurahSegment: Equatable, Sendable {
        public let surahID: Int
        public let surahName: String
        public let firstAyah: Int
        public let lastAyah: Int
    }

    public let segments: [SurahSegment]
    /// Pages in reading order.
    public let pages: [Int]
    /// Juz numbers in reading order.
    public let juz: [Int]
    /// Printed lines the passage's ayahs occupy, summed per page (a shared line counts once). Surah headers and a basmala that
    /// is not an ayah are not counted; the first and last lines may be partial, so a screen says «نحو». `nil` when the map
    /// gives no usable lines for one of the ayahs.
    public let lineCount: Int?
}

extension QuranResourceCatalog {
    public func passageFacts(_ range: QuranAyahRange) -> QuranPassageFacts? {
        let records = (range.first...range.last).compactMap { ayah(id: $0) }
        guard records.count == range.last - range.first + 1 else { return nil }

        var segments: [QuranPassageFacts.SurahSegment] = []
        var pages: [Int] = [], juz: [Int] = []
        var linesByPage: [Int: Set<Int>] = [:]
        var linesKnown = true
        for record in records {
            if let last = segments.last, last.surahID == record.surahID {
                segments[segments.count - 1] = .init(surahID: last.surahID, surahName: last.surahName, firstAyah: last.firstAyah, lastAyah: record.ayahNumber)
            } else {
                segments.append(.init(surahID: record.surahID, surahName: record.surahNameArabic, firstAyah: record.ayahNumber, lastAyah: record.ayahNumber))
            }
            if pages.last != record.page { pages.append(record.page) }
            if juz.last != record.juz { juz.append(record.juz) }
            if record.lineStart >= 1, record.lineStart <= record.lineEnd {
                linesByPage[record.page, default: []].formUnion(record.lineStart...record.lineEnd)
            } else {
                linesKnown = false
            }
        }
        let lineCount = linesKnown ? linesByPage.values.reduce(0) { $0 + $1.count } : nil
        return QuranPassageFacts(segments: segments, pages: pages, juz: juz, lineCount: lineCount)
    }
}
