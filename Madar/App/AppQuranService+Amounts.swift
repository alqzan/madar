import Foundation
import MadarCore
import MadarQuran

extension AppQuranService {
    func memorizationAmount(_ value: QuranDailyHifz?, unit: QuranHifzUnit, catalog: QuranResourceCatalog) throws -> String {
        guard let value else { return "" }
        switch value.balance { case .rest: return "راحة"; case .consolidation: return "تثبيت"; case .complete: return "اكتمل"; default: break }
        guard let range = value.portion else { return "" }
        if unit == .ayah { return QuranMemorizationCopy.ayahs(range.last - range.first + 1, digits: numerals) }
        let portions = try QuranPortionEngine.pages(for: range, catalog: catalog)
        let whole = portions.filter(\.wholePage).count
        let partial = Set(portions.filter { !$0.wholePage }.map(\.page))
        let lines = catalog.layout?.pages.filter { partial.contains($0.page) }.reduce(0) { total, page in
            total + page.lines.filter { $0.words.contains { (range.first...range.last).contains($0.ayahID) } }.count
        } ?? 0
        // Owner, 19 Dec 2026: «لا تكتب صفحة، اكتب وجه أو نص وجه أو ربع وجه».
        return QuranMemorizationCopy.faceShare(lines: whole * QuranMemorizationCopy.linesPerFace + lines, digits: numerals)
    }
}
enum QuranMemorizationCopy {
    static let linesPerFace = 15
    /// An amount in faces to the nearest quarter: «ربع وجه»، «نصف وجه»، «وجه»، «وجه وربع»، «وجهان ونصف»، «٣ أوجه». Never below a quarter.
    static func faceShare(lines: Int, digits: MadarNumberFormatter) -> String {
        guard lines > 0 else { return "" }
        let quarters = max(1, Int((Double(lines) * 4 / Double(linesPerFace)).rounded()))
        let whole = quarters / 4, fraction = ["", "ربع", "نصف", "ثلاثة أرباع"][quarters % 4]
        if whole == 0 { return fraction + " وجه" }
        let faces = whole == 1 ? "وجه" : QuranDayCloseCopy.faces(whole, digits: digits)
        return fraction.isEmpty ? faces : faces + " و" + fraction
    }
    static func pages(_ count: Int, digits: MadarNumberFormatter) -> String {
        let formatted = digits.string(count)
        return String(localized: "quran.newHifzPages", defaultValue: "\(count) \(formatted)", table: "Quran", locale: Locale(identifier: "ar"))
    }
    static func lines(_ count: Int, digits: MadarNumberFormatter) -> String {
        let formatted = digits.string(count)
        return String(localized: "quran.newHifzLines", defaultValue: "\(count) \(formatted)", table: "Quran", locale: Locale(identifier: "ar"))
    }
    static func ayahs(_ count: Int, digits: MadarNumberFormatter) -> String {
        let formatted = digits.string(count)
        return String(localized: "quran.planAyahs", defaultValue: "\(count) \(formatted)", table: "Quran", locale: Locale(identifier: "ar"))
    }
}
