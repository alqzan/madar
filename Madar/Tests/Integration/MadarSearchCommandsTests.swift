import XCTest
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
}
