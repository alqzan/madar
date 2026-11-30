import XCTest
import UIKit
@testable import Madar

/// Owner, 30 Nov 2026 («draw-icons»: «عدل كل ماتراه مناسب»): rooms and Madar's own concepts use glyphs drawn on the room-icon
/// grid instead of generic system symbols. A hand-made habit's name picks one for display only.
final class MadarGlyphTests: XCTestCase {
    func testAHabitNamePicksItsDrawnGlyph() {
        let cases: [(String, String)] = [
            ("التسبيح", "MadarTasbih"), ("الاستغفار مئة", "MadarTasbih"), ("حفظ القرآن", "MadarRahl"), ("مراجعة الحفظ", "MadarRahl"),
            ("صيام الاثنين", "MadarFasting"), ("قيام الليل", "MadarQiyam"), ("الوتر", "MadarQiyam"),
            ("أذكار المساء", "moon"), ("أذكار الصباح", "sun.max"), ("قراءة كتاب", "book"), ("مذاكرة", "book"), ("الماء", "drop"),
        ]
        for (name, glyph) in cases { XCTAssertEqual(HabitNameGlyph.symbol(for: name), glyph, name) }
        XCTAssertNil(HabitNameGlyph.symbol(for: "ترتيب الغرفة"))
    }

    @MainActor func testEveryDrawnGlyphTheAppNamesIsInTheBundle() {
        let names = ["MadarMihbara", "MadarMihbaraSelected", "MadarMoney", "MadarMoneySelected", "MadarTasbih", "MadarRahl",
                     "MadarFasting", "MadarQiyam", "MadarAyah", "MadarHizb", "MadarJuz"]
            + AppSession.tabInfo.values.map(\.symbol) + BahwBlock.built.map(\.symbol)
            + QuranUIIndexUnit.allCases.map(\.icon)
        for name in Set(names) where name.hasPrefix("Madar") { XCTAssertNotNil(UIImage(named: name), name) }
        // The money and Mihbara tabs now use drawn glyphs, each with its filled form for the selected state.
        XCTAssertEqual(AppSession.tabInfo["money"]?.symbol, "MadarMoney")
        XCTAssertEqual(AppSession.tabInfo["mihbara"]?.symbol, "MadarMihbara")
    }
}
